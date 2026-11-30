import { Router, type Request }            from 'express';
import { z }                               from 'zod';
import { supabaseAdmin }                   from '../../config/supabase.js';
import { requireAdmin, requirePermission } from '../../middleware/require-admin.js';
import { HttpError, sendError }            from '../../utils/http.js';

const uuid = z.string().uuid();
const profileFields = {
  billing_name         : z.string().trim().min(1).max(200),
  legal_registered_name: z.string().trim().min(1).max(250).nullable().optional(),
  gstin                : z.string().trim().min(1).max(15).transform(v => v.toUpperCase()).nullable().optional(),
  pan                  : z.string().trim().min(1).max(10).transform(v => v.toUpperCase()).nullable().optional(),
  gst_registration_type: z.enum(['regular', 'composition', 'unregistered', 'other']).nullable().optional(),
  address_line_1       : z.string().trim().min(1).max(300),
  address_line_2       : z.string().trim().min(1).max(300).nullable().optional(),
  area_locality        : z.string().trim().min(1).max(200).nullable().optional(),
  city                 : z.string().trim().min(1).max(120),
  state                : z.string().trim().min(1).max(120),
  pin_code             : z.string().trim().min(1).max(20),
  country              : z.string().trim().min(1).max(120),
  contact_name         : z.string().trim().min(1).max(200).nullable().optional(),
  contact_phone        : z.string().trim().min(1).max(50).nullable().optional(),
  contact_email        : z.string().trim().email().max(254).nullable().optional(),
};
const createSchema = z.object(profileFields).strict();
const patchSchema  = z.object(
  {
    billing_name         : profileFields.billing_name.optional(),
    legal_registered_name: profileFields.legal_registered_name,
    gstin                : profileFields.gstin,
    pan                  : profileFields.pan,
    gst_registration_type: profileFields.gst_registration_type,
    address_line_1       : profileFields.address_line_1.optional(),
    address_line_2       : profileFields.address_line_2,
    area_locality        : profileFields.area_locality,
    city                 : profileFields.city.optional(),
    state                : profileFields.state.optional(),
    pin_code             : profileFields.pin_code.optional(),
    country              : profileFields.country.optional(),
    contact_name         : profileFields.contact_name,
    contact_phone        : profileFields.contact_phone,
    contact_email        : profileFields.contact_email,
      }
).strict().refine(v => Object.keys(v).length > 0, 'At least one field is required.');

const reasonSchema = z.object({ reason: z.string().trim().min(1).max(1000) }).strict();

function id(value: string | string[] | undefined, label: string): string {
  const parsed = uuid.safeParse(value);
  if (!parsed.success) {
    throw new HttpError(400, `A valid ${label} is required.`, 'INVALID_ID');
  }
  return parsed.data;
}
function dbError(error: { code?: string; message?: string }): never {
  const m = error.message ?? '';
  if (m.includes('CUSTOMER_NOT_FOUND')) {
    throw new HttpError(404, 'Customer not found.', 'CUSTOMER_NOT_FOUND');
  }
  if (m.includes('BRANCH_NOT_FOUND')) {
    throw new HttpError(404, 'Branch not found under this customer.', 'BRANCH_NOT_FOUND');
  }
  if (m.includes('BILLING_PROFILE_NOT_FOUND')) {
    throw new HttpError(404, 'Billing profile not found.', 'BILLING_PROFILE_NOT_FOUND');
  }
  if (m.includes('ARCHIVED_READ_ONLY')) {
    throw new HttpError(409, 'Archived customers and branches are read-only.', 'ARCHIVED_READ_ONLY');
  }
  if (m.includes('ADMIN_PERMISSION_DENIED') || error.code === '42501') {
    throw new HttpError(403, 'You do not have permission to perform this operation.', 'INSUFFICIENT_PERMISSION');
  }
  if (m.includes('BILLING_PROFILE_IS_CURRENTLY_SELECTED')) {
    throw new HttpError(409, 'Select a replacement billing profile before deactivating this profile.', 'BILLING_PROFILE_IN_USE');
  }
  if (m.includes('CUSTOMER_BILLING_PROFILE_MUST_BE_ACTIVE') || m.includes('BRANCH_BILLING_PROFILE_MUST_BE_ACTIVE')) {
    throw new HttpError(409, 'Choose an active billing profile owned by the selected customer or branch.', 'BILLING_PROFILE_MUST_BE_ACTIVE');
  }
  if (m.includes('BILLING_CONFIGURATION_REASON_REQUIRED')) {
    throw new HttpError(400, 'A reason is required for configuration changes.', 'REASON_REQUIRED');
  }
  if (m.includes('BILLING_PROFILE_FIELDS_INVALID') || m.includes('BILLING_PROFILE_ARGUMENT_INVALID') || m.includes('BILLING_PROFILE_STATUS_INVALID') || m.includes('BRANCH_BILLING_CONFIGURATION_INVALID')) {
    throw new HttpError(400, 'Billing data is invalid.', 'INVALID_BILLING_DATA');
  }
  if (error.code === '23514' || error.code === '23503' || error.code === '23505') {
    throw new HttpError(409, 'The operation conflicts with a billing lifecycle or ownership rule.', 'BILLING_INTEGRITY_CONFLICT');
  }
  if (error.code === '23502' || error.code === '22P02' || error.code === '22001' || error.code === '22023') {
    throw new HttpError(400, 'A required field is missing or a value is invalid.', 'INVALID_BILLING_DATA');
  }
  throw new Error(m || 'Billing database operation failed.');
}

async function assertCustomer(customerId: string) {
  const { data, error } = await supabaseAdmin.from('customers').select('id,customer_type,status').eq('id', customerId).maybeSingle();
  if (error) {
    throw error;
  }
  if (!data) {
    throw new HttpError(404, 'Customer not found.', 'CUSTOMER_NOT_FOUND');
  }
  return data;
}
async function assertBranch(customerId: string, branchId: string) {
  const { data, error } = await supabaseAdmin.from('customer_branches').select('id,status').eq('id', branchId).eq('customer_id', customerId).maybeSingle();
  if (error) {
    throw error;
  }
  if (!data) {
    throw new HttpError(404, 'Branch not found under this customer.', 'BRANCH_NOT_FOUND');
  }
  return data;
}
async function rpc(name: string, args: Record<string, unknown>) {
  const { data, error } = await supabaseAdmin.rpc(name, args);
  if (error) dbError(error);
  return data;
}

function profileRouter(owner: 'customer' | 'branch') {
  const router = Router({ mergeParams: true });
  router.get('/', requireAdmin, async (req, res) => {
    try {
      await requirePermission(req, 'customers', 'view');
      const customerId = id(req.params.customerId, 'customer ID');
      const ownerId    = owner === 'customer' ? customerId : id(req.params.branchId, 'branch ID');

      if (owner === 'customer') {
        await assertCustomer(customerId);
      } else {
        await assertBranch(customerId, ownerId);
      }
      const table  = owner === 'customer' ? 'customer_billing_profiles' : 'branch_billing_profiles';
      const column = owner === 'customer' ? 'customer_id' : 'branch_id';

      const { data, error } = await supabaseAdmin.from(table).select('*').eq(column, ownerId).order('created_at', { ascending: false });
      if (error) {
        throw error;
      }
      return res.json({ billing_profiles: data ?? [] });
    } catch (error) { 
      return sendError(res, error); 
    }
  });

  router.post('/', requireAdmin, async (req, res) => {
    try {
      await requirePermission(req, 'customers', 'manage');
      const customerId = id(req.params.customerId, 'customer ID');
      const ownerId    = owner === 'customer' ? customerId : id(req.params.branchId, 'branch ID');
      if (owner === 'customer') {
        await assertCustomer(customerId);
      } else {
        await assertBranch(customerId, ownerId);
      }
      const body = createSchema.parse(req.body);
      if (body.gstin && !/^\d{2}[A-Z]{5}\d{4}[A-Z][1-9A-Z]Z[0-9A-Z]$/.test(body.gstin)) {
        throw new HttpError(400, 'GSTIN structure is invalid.', 'INVALID_GSTIN');
      }
      if (body.pan && !/^[A-Z]{5}\d{4}[A-Z]$/.test(body.pan)) {
        throw new HttpError(400, 'PAN structure is invalid.', 'INVALID_PAN');
      }
      const result = await rpc('mutate_billing_profile', { p_owner_type: owner, p_owner_id: ownerId, p_action: 'create', p_profile_id: null, p_data: body, p_actor_id: req.admin!.id });
      return res.status(201).json({ billing_profile: result });
    } catch (error) { return sendError(res, error); }
  });
  router.patch('/:profileId', requireAdmin, async (req, res) => {
    try {
      await requirePermission(req, 'customers', 'manage');
      const customerId = id(req.params.customerId, 'customer ID');
      const ownerId    = owner === 'customer' ? customerId : id(req.params.branchId, 'branch ID');
      const profileId  = id(req.params.profileId, 'profile ID');
      if (owner === 'customer') await assertCustomer(customerId); else await assertBranch(customerId, ownerId);
      const body = patchSchema.parse(req.body);
      if (body.gstin && !/^\d{2}[A-Z]{5}\d{4}[A-Z][1-9A-Z]Z[0-9A-Z]$/.test(body.gstin)) {
        throw new HttpError(400, 'GSTIN structure is invalid.', 'INVALID_GSTIN');
      }
      if (body.pan && !/^[A-Z]{5}\d{4}[A-Z]$/.test(body.pan)) {
        throw new HttpError(400, 'PAN structure is invalid.', 'INVALID_PAN');
      }
      const result = await rpc('mutate_billing_profile', { p_owner_type: owner, p_owner_id: ownerId, p_action: 'update', p_profile_id: profileId, p_data: body, p_actor_id: req.admin!.id });
      return res.json({ billing_profile: result });
    } catch (error) { return sendError(res, error); }
  });
  router.patch('/:profileId/status', requireAdmin, async (req, res) => {
    try {
      await requirePermission(req, 'customers', 'manage');
      const customerId = id(req.params.customerId, 'customer ID');
      const ownerId    = owner === 'customer' ? customerId : id(req.params.branchId, 'branch ID');
      const profileId  = id(req.params.profileId, 'profile ID');
      if (owner === 'customer') {
        await assertCustomer(customerId); 
      } else {
        await assertBranch(customerId, ownerId);
      }
      const body   = z.object({ status: z.enum(['active', 'inactive']) }).strict().parse(req.body);
      const result = await rpc('mutate_billing_profile', { p_owner_type: owner, p_owner_id: ownerId, p_action: 'set_status', p_profile_id: profileId, p_data: body, p_actor_id: req.admin!.id });
      return res.json({ billing_profile: result });
    } catch (error) { 
      return sendError(res, error); 
    }
  });
  return router;
}

export const customerBillingProfilesRouter = profileRouter('customer');
export const branchBillingProfilesRouter   = profileRouter('branch');

export const customerBillingConfigurationRouter = Router({ mergeParams: true });
customerBillingConfigurationRouter.get('/', requireAdmin, async (req, res) => {
  try {
    await requirePermission(req, 'customers', 'view');
    const customerId = id(req.params.customerId, 'customer ID'); await assertCustomer(customerId);
    const { data: config, error } = await supabaseAdmin.from('customer_billing_configuration').select('customer_id,default_billing_profile_id,created_at,updated_at').eq('customer_id', customerId).maybeSingle();
    if (error) {
      throw error;
    }
    let profile = null;
    if (config?.default_billing_profile_id) {
      const result = await supabaseAdmin.from('customer_billing_profiles').select('*').eq('id', config.default_billing_profile_id).maybeSingle();
      if (result.error) {
        throw result.error; profile = result.data;
      }
    }
    return res.json({ customer_id: customerId, default_billing_profile_id: config?.default_billing_profile_id ?? null, effective_profile: profile, source: 'customer' });
  } catch (error) { return sendError(res, error); }
});
customerBillingConfigurationRouter.put('/', requireAdmin, async (req, res) => {
  try {
    await requirePermission(req, 'customers', 'manage');
    const customerId = id(req.params.customerId, 'customer ID'); await assertCustomer(customerId);
    const body       = z.object({ default_billing_profile_id: uuid.nullable(), reason: reasonSchema.shape.reason }).strict().parse(req.body);
    const result     = await rpc('set_customer_billing_configuration', { p_customer_id: customerId, p_default_profile_id: body.default_billing_profile_id, p_reason: body.reason, p_actor_id: req.admin!.id });
    return res.json({ configuration: result });
  } catch (error) { 
    return sendError(res, error); 
  }
});

export const branchBillingConfigurationRouter = Router({ mergeParams: true });
branchBillingConfigurationRouter.get('/', requireAdmin, async (req, res) => {
  try {
    await requirePermission(req, 'customers', 'view');
    const customerId              = id(req.params.customerId, 'customer ID'); const branchId = id(req.params.branchId, 'branch ID'); await assertCustomer(customerId); await assertBranch(customerId, branchId);
    const { data: config, error } = await supabaseAdmin.from('branch_billing_configuration').select('branch_id,billing_mode,default_billing_profile_id,created_at,updated_at').eq('branch_id', branchId).maybeSingle();
    if (error) {
      throw error;
    }
    const mode      = config?.billing_mode ?? 'inherit_parent';
    const profileId = mode === 'independent' ? config?.default_billing_profile_id : null;
    const table     = mode === 'independent' ? 'branch_billing_profiles' : 'customer_billing_profiles';

    const { data: parentConfig, error: parentError } = await supabaseAdmin.from('customer_billing_configuration').select('default_billing_profile_id').eq('customer_id', customerId).maybeSingle();
    if (parentError) {
      throw parentError;
    }
    const effectiveId = profileId ?? (mode === 'inherit_parent' ? parentConfig?.default_billing_profile_id : null);
    let profile = null;
    if (effectiveId) { 
      const result = await supabaseAdmin.from(table).select('*').eq('id', effectiveId).maybeSingle(); if (result.error) throw result.error; profile = result.data; 
    }
    return res.json({ branch_id: branchId, billing_mode: mode, default_billing_profile_id: profileId, parent_default_billing_profile_id: parentConfig?.default_billing_profile_id ?? null, effective_profile: profile, source: mode === 'independent' ? 'branch' : 'parent' });
  } catch (error) { 
    return sendError(res, error); 
  }
});
branchBillingConfigurationRouter.put('/', requireAdmin, async (req, res) => {
  try {
    await requirePermission(req, 'customers', 'manage');
    const customerId = id(req.params.customerId, 'customer ID'); 
    const branchId   = id(req.params.branchId, 'branch ID'); 
    await assertCustomer(customerId); 
    await assertBranch(customerId, branchId);
    const body       = z.object({ billing_mode: z.enum(['inherit_parent', 'independent']), default_billing_profile_id: uuid.nullable(), reason: reasonSchema.shape.reason }).strict().parse(req.body);
    const result     = await rpc('set_branch_billing_configuration', { p_customer_id: customerId, p_branch_id: branchId, p_billing_mode: body.billing_mode, p_default_profile_id: body.default_billing_profile_id, p_reason: body.reason, p_actor_id: req.admin!.id });
    return res.json({ configuration: result });
  } catch (error) { 
    return sendError(res, error); 
  }
});
