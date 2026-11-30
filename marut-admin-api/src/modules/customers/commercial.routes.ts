import { Router }                                                     from 'express';
import { z }                                                          from 'zod';
import { supabaseAdmin }                                              from '../../config/supabase.js';
import { requireAdmin, requirePermission, requireGranularPermission } from '../../middleware/require-admin.js';
import { HttpError, sendError }                                       from '../../utils/http.js';

const uuid         = z.string().uuid();
const termType     = z.enum(['due_immediately', 'due_on_delivery', 'net_days', 'fixed_day_monthly', 'custom']);
const mode         = z.enum(['inherit_parent', 'independent']);
const optionFields = {
    name              : z.string().trim().min(1).max(120),
    term_type         : termType,
    net_days          : z.number().int().positive().nullable().optional(),
    monthly_due_day   : z.number().int().min(1).max(31).nullable().optional(),
    last_day_of_month : z.boolean().optional(),
    due_month_offset  : z.number().int().min(0).max(1).nullable().optional(),
    custom_description: z.string().trim().min(1).max(500).nullable().optional(),
};
const optionCreate = z.object(optionFields).strict();
const optionPatch  = z.object({
    name              : optionFields.name.optional(), 
    term_type         : optionFields.term_type.optional(),
    net_days          : optionFields.net_days, 
    monthly_due_day   : optionFields.monthly_due_day,
    last_day_of_month : optionFields.last_day_of_month, 
    due_month_offset  : optionFields.due_month_offset,
    custom_description: optionFields.custom_description,
}).strict().refine(v => Object.keys(v).length > 0, 'At least one field is required.');

const customerTermsSchema = z.object({
    payment_term_option_id: uuid.nullable(),
    custom_payment_terms  : z.string().trim().min(1).max(500).nullable().optional(),
}).strict();

const branchTermsSchema = z.object({
    payment_terms_mode    : mode,
    payment_term_option_id: uuid.nullable().optional(),
    custom_payment_terms  : z.string().trim().min(1).max(500).nullable().optional(),
    reason                : z.string().trim().min(1).max(500),
}).strict();

const creditLimitSchema = z.object({
    credit_limit_amount: z.number().min(0).max(9999999999.99).multipleOf(0.01).nullable(),
    reason             : z.string().trim().min(1).max(500),
}).strict();

const branchCreditSchema = z.object({
    credit_limit_mode  : mode,
    credit_limit_amount: z.number().min(0).max(9999999999.99).multipleOf(0.01).nullable().optional(),
    reason             : z.string().trim().min(1).max(500),
}).strict();

function parseId(value: string | string[] | undefined, label: string) {
  // Express route params may be typed as string | string[] | undefined.
  // Accept only a single string value; repeated/missing params are invalid.
  const normalized = Array.isArray(value)
    ? (value.length === 1 ? value[0] : undefined)
    : value;

  const parsed = uuid.safeParse(normalized);

  if (!parsed.success) {
    throw new HttpError(
      400,
      `A valid ${label} is required.`,
      `INVALID_${label.toUpperCase().replaceAll(' ', '_')}`
    );
  }

  return parsed.data;
}

function mapDbError(error: { code?: string; message?: string }): never {
    const m = error.message ?? '';
    if (m.includes('CUSTOMER_NOT_FOUND')) {
        throw new HttpError(404, 'Customer not found.', 'CUSTOMER_NOT_FOUND');
    }
    if (m.includes('BRANCH_NOT_FOUND')) {
        throw new HttpError(404, 'Branch not found under this customer.', 'BRANCH_NOT_FOUND');
    }
    if (m.includes('PAYMENT_TERM_OPTION_NOT_FOUND')) {
        throw new HttpError(404, 'Payment-term option not found.', 'PAYMENT_TERM_OPTION_NOT_FOUND');
    }
    if (m.includes('CUSTOMER_ARCHIVED_READ_ONLY')) {
        throw new HttpError(409, 'Archived customers are read-only.', 'CUSTOMER_ARCHIVED_READ_ONLY');
    }
    if (m.includes('BRANCH_ARCHIVED_READ_ONLY')) {
        throw new HttpError(409, 'Archived branches are read-only.', 'BRANCH_ARCHIVED_READ_ONLY');
    }
    if (m.includes('ADMIN_GRANULAR_PERMISSION_DENIED') || m.includes('ADMIN_PERMISSION_DENIED') || error.code === '42501') {
        throw new HttpError(403, 'You do not have permission to perform this operation.', 'INSUFFICIENT_PERMISSION');
    }
    if (m.includes('CUSTOMER_BRANCH_NOT_ALLOWED')) {
        throw new HttpError(409, 'Only Business customers can have branches.', 'BRANCH_REQUIRES_BUSINESS_CUSTOMER');
    }
    if (m.includes('PAYMENT_TERM_OPTION_ACTION_INVALID') || m.includes('PAYMENT_TERM_OPTION_DATA_INVALID') || m.includes('PAYMENT_TERM_OPTION_REQUIRED_FIELDS_MISSING') || m.includes('PAYMENT_TERM_OPTION_ID_REQUIRED') || m.includes('PAYMENT_TERM_OPTION_STATUS_REQUIRED') || m.includes('PAYMENT_TERM_OPTION_STATUS_USE_STATUS_ACTION')) {
        throw new HttpError(400, 'The payment-term option data is invalid.', 'INVALID_PAYMENT_TERM_OPTION');
    }
    if (m.includes('PAYMENT_TERM_OPTION_MUST_BE_ACTIVE')) {
        throw new HttpError(409, 'Only active payment-term options can be assigned to new configurations.', 'PAYMENT_TERM_OPTION_INACTIVE');
    }
    if (m.includes('CREDIT_LIMIT_REASON_REQUIRED') || m.includes('CREDIT_LIMIT_CONFIGURATION_REQUIRED') || m.includes('PAYMENT_TERMS_REASON_REQUIRED')) {
        throw new HttpError(400, 'A reason and complete commercial configuration are required.', 'COMMERCIAL_CHANGE_REASON_REQUIRED');
    }
    if (m.includes('INDEPENDENT_PAYMENT_TERMS_REQUIRED') || m.includes('INHERITED_PAYMENT_TERMS_MUST_NOT_STORE_OVERRIDE') || m.includes('INDEPENDENT_CREDIT_LIMIT_REQUIRED') || m.includes('INHERITED_CREDIT_LIMIT_MUST_BE_NULL')) {
        throw new HttpError(400, 'The selected inheritance mode and override values are inconsistent.', 'COMMERCIAL_CONFIGURATION_INVALID');
    }
    if (m.includes('CUSTOM_PAYMENT_TERMS_INVALID') || m.includes('CREDIT_LIMIT_INVALID') || m.includes('PAYMENT_TERMS_MODE_REQUIRED')) {
        throw new HttpError(400, 'The commercial configuration is invalid.', 'COMMERCIAL_CONFIGURATION_INVALID');
    }
    if (['23502', '22P02', '22001', '22023'].includes(error.code ?? '')) {
        throw new HttpError(400, 'A required field is missing or a value is invalid.', 'INVALID_PAYMENT_TERM_OPTION');
    }
    if (error.code === '23505') {
        throw new HttpError(409, 'A payment-term option with this name already exists.', 'PAYMENT_TERM_NAME_CONFLICT');
    }
    if (error.code === '23514' || error.code === '23503') {
        throw new HttpError(409, 'The operation conflicts with a commercial configuration integrity rule.', 'COMMERCIAL_INTEGRITY_CONFLICT');
    }
    throw new Error(m || 'Commercial configuration operation failed.');
}

async function rpc(name: string, args: Record<string, unknown>) {
    const { data, error } = await supabaseAdmin.rpc(name, args);
    if (error) {
        mapDbError(error);
    }
    return data;
}
async function getCustomer(customerId: string) {
    const { data, error } = await supabaseAdmin.from('customers').select('id,customer_type,status').eq('id', customerId).maybeSingle();
    if (error) {
        throw error;
    }
    if (!data) {
        throw new HttpError(404, 'Customer not found.', 'CUSTOMER_NOT_FOUND');
    }
    return data;
}
async function getBranch(customerId: string, branchId: string) {
    const { data, error } = await supabaseAdmin.from('customer_branches').select('id,customer_id,status').eq('id', branchId).eq('customer_id', customerId).maybeSingle();
    if (error) {
        throw error;
    }
    if (!data) {
        throw new HttpError(404, 'Branch not found under this customer.', 'BRANCH_NOT_FOUND');
    }
    return data;
}

export const paymentTermOptionsRouter = Router();

paymentTermOptionsRouter.get('/', requireAdmin, async (req, res) => {
    try {
        await requirePermission(req, 'customers', 'view');
        const includeInactive = req.query.include_inactive === 'true';
        let query             = supabaseAdmin.from('payment_term_options').select('*').order('name');
        if (!includeInactive) {
            query = query.eq('is_active', true);
        }
        const { data, error } = await query;
        if (error) {
            throw error;
        }
        return res.json({ payment_term_options: data ?? [] });
    } catch (e) { 
        return sendError(res, e); 
    }
});

paymentTermOptionsRouter.post('/', requireAdmin, async (req, res) => {
    try {
        await requirePermission(req, 'customers', 'manage');
        const body   = optionCreate.parse(req.body);
        const result = await rpc('mutate_payment_term_option', { p_action: 'create', p_option_id: null, p_data: body, p_actor_id: req.admin!.id });
        return res.status(201).json({ payment_term_option: result });
    } catch (e) { 
        return sendError(res, e); 
    }
});

paymentTermOptionsRouter.patch('/:optionId', requireAdmin, async (req, res) => {
    try {
        await requirePermission(req, 'customers', 'manage');
        const optionId = parseId(req.params.optionId, 'payment-term option ID');
        const body     = optionPatch.parse(req.body);
        const result   = await rpc('mutate_payment_term_option', { p_action: 'update', p_option_id: optionId, p_data: body, p_actor_id: req.admin!.id });
        return res.json({ payment_term_option: result });
    } catch (e) { 
        return sendError(res, e); 
    }
});
paymentTermOptionsRouter.patch('/:optionId/status', requireAdmin, async (req, res) => {
    try {
        await requirePermission(req, 'customers', 'manage');
        const optionId = parseId(req.params.optionId, 'payment-term option ID');
        const body     = z.object({ is_active: z.boolean() }).strict().parse(req.body);
        const result   = await rpc('mutate_payment_term_option', { p_action: 'set_status', p_option_id: optionId, p_data: body, p_actor_id: req.admin!.id });
        return res.json({ payment_term_option: result });
    } catch (e) { 
        return sendError(res, e); 
    }
});

export const customerCommercialRouter = Router({ mergeParams: true });
customerCommercialRouter.get('/', requireAdmin, async (req, res) => {
    try {
        await requirePermission(req, 'customers', 'view');
        const customerId = parseId(req.params.customerId, 'customer ID');
        await getCustomer(customerId);
        const { data, error } = await supabaseAdmin.from('customer_commercial_configuration').select('*,payment_term_options(*)').eq('customer_id', customerId).maybeSingle();
        if (error) {
            throw error;
        }
        return res.json({ customer_id: customerId, commercial_configuration: data });
    } catch (e) { 
        return sendError(res, e); 
    }
});
customerCommercialRouter.patch('/payment-terms', requireAdmin, async (req, res) => {
    try {
        await requirePermission(req, 'customers', 'manage');
        const customerId = parseId(req.params.customerId, 'customer ID');
        await getCustomer(customerId);
        const body   = customerTermsSchema.parse(req.body);
        const result = await rpc('set_customer_payment_terms', {
            p_customer_id           : customerId,
            p_payment_term_option_id: body.payment_term_option_id, p_custom_payment_terms: body.custom_payment_terms ?? null, p_actor_id: req.admin!.id
        });
        return res.json({ commercial_configuration: result });
    } catch (e) { 
        return sendError(res, e); 
    }
});
customerCommercialRouter.patch('/credit-limit', requireAdmin, async (req, res) => {
    try {
        await requireGranularPermission(req, 'customers.credit_limits.manage');
        const customerId = parseId(req.params.customerId, 'customer ID');
        await getCustomer(customerId);
        const body   = creditLimitSchema.parse(req.body);
        const result = await rpc('set_customer_credit_limit', {
            p_customer_id        : customerId,
            p_credit_limit_amount: body.credit_limit_amount, 
            p_reason             : body.reason, 
            p_actor_id           : req.admin!.id
        });
        return res.json({ credit_limit: result });
    } catch (e) { return sendError(res, e); }
});
customerCommercialRouter.get('/credit-limit-history', requireAdmin, async (req, res) => {
    try {
        await requirePermission(req, 'customers', 'view');
        const customerId = parseId(req.params.customerId, 'customer ID');
        await getCustomer(customerId);
        const { data, error } = await supabaseAdmin.from('customer_credit_limit_history').select('*').eq('customer_id', customerId).is('branch_id', null).order('changed_at', { ascending: false }).order('id', { ascending: false });
        if (error) {
            throw error;
        }
        return res.json({ history: data ?? [] });
    } catch (e) { 
        return sendError(res, e); 
    }
});

export const branchCommercialRouter = Router({ mergeParams: true });
branchCommercialRouter.get('/', requireAdmin, async (req, res) => {
    try {
        await requirePermission(req, 'customers', 'view');
        const customerId = parseId(req.params.customerId, 'customer ID');
        const branchId = parseId(req.params.branchId, 'branch ID');
        await getCustomer(customerId); await getBranch(customerId, branchId);
        const [{ data: parent, error: parentError }, { data: branch, error: branchError }, { data: retained, error: retainedError }] = await Promise.all([
            supabaseAdmin.from('customer_commercial_configuration').select('*,payment_term_options(*)').eq('customer_id', customerId).maybeSingle(),
            supabaseAdmin.from('branch_commercial_configuration').select('*,payment_term_options(*)').eq('branch_id', branchId).maybeSingle(),
            supabaseAdmin.from('branch_commercial_configuration_retained').select('payment_term_option_id,custom_payment_terms,retained_at').eq('branch_id', branchId).maybeSingle(),
        ]);
        if (parentError) throw parentError; if (branchError) throw branchError; if (retainedError) throw retainedError;
        const termsMode = branch?.payment_terms_mode ?? 'inherit_parent';
        const creditMode = branch?.credit_limit_mode ?? 'inherit_parent';
        return res.json({
            customer_id: customerId, branch_id: branchId,
            payment_terms: {
                mode: termsMode, source: termsMode === 'independent' ? 'branch' : 'parent',
                effective: termsMode === 'independent' ? branch : parent, retained_independent: retained ?? null
            },
            credit_limit: {
                mode: creditMode, source: creditMode === 'independent' ? 'branch' : 'parent',
                amount: creditMode === 'independent' ? branch?.credit_limit_amount ?? null : parent?.credit_limit_amount ?? null,
                semantics: (creditMode === 'independent' ? branch?.credit_limit_amount : parent?.credit_limit_amount) == null ? 'unlimited' : 'configured'
            },
            stored_configuration: branch ?? null,
        });
    } catch (e) { return sendError(res, e); }
});
branchCommercialRouter.patch('/payment-terms', requireAdmin, async (req, res) => {
    try {
        await requirePermission(req, 'customers', 'manage');
        const customerId = parseId(req.params.customerId, 'customer ID'); const branchId = parseId(req.params.branchId, 'branch ID');
        await getCustomer(customerId); await getBranch(customerId, branchId);
        const body = branchTermsSchema.parse(req.body);
        const result = await rpc('set_branch_payment_terms', {
            p_customer_id: customerId, p_branch_id: branchId,
            p_mode: body.payment_terms_mode, p_payment_term_option_id: body.payment_terms_mode === 'inherit_parent' ? null : body.payment_term_option_id ?? null,
            p_custom_payment_terms: body.payment_terms_mode === 'inherit_parent' ? null : body.custom_payment_terms ?? null,
            p_reason: body.reason, p_actor_id: req.admin!.id
        });
        return res.json({ commercial_configuration: result });
    } catch (e) { return sendError(res, e); }
});
branchCommercialRouter.patch('/credit-limit', requireAdmin, async (req, res) => {
    try {
        await requireGranularPermission(req, 'customers.credit_limits.manage');
        const customerId = parseId(req.params.customerId, 'customer ID'); const branchId = parseId(req.params.branchId, 'branch ID');
        await getCustomer(customerId); await getBranch(customerId, branchId);
        const body = branchCreditSchema.parse(req.body);
        const result = await rpc('set_branch_credit_limit', {
            p_customer_id: customerId, p_branch_id: branchId,
            p_mode: body.credit_limit_mode, p_credit_limit_amount: body.credit_limit_mode === 'inherit_parent' ? null : body.credit_limit_amount ?? null,
            p_reason: body.reason, p_actor_id: req.admin!.id
        });
        return res.json({ credit_limit: result });
    } catch (e) { return sendError(res, e); }
});
branchCommercialRouter.get('/configuration-history', requireAdmin, async (req, res) => {
    try {
        await requirePermission(req, 'customers', 'view');
        const customerId = parseId(req.params.customerId, 'customer ID'); 
        const branchId = parseId(req.params.branchId, 'branch ID');
        await getCustomer(customerId); await getBranch(customerId, branchId);
        const { data, error } = await supabaseAdmin.from('branch_commercial_configuration_history').select('*')
            .eq('customer_id', customerId).eq('branch_id', branchId).order('changed_at', { ascending: false }).order('id', { ascending: false });
        if (error) throw error;
        return res.json({ history: data ?? [] });
    } catch (e) { return sendError(res, e); }
});

branchCommercialRouter.get('/credit-limit-history', requireAdmin, async (req, res) => {
    try {
        await requirePermission(req, 'customers', 'view');
        const customerId = parseId(req.params.customerId, 'customer ID'); 
        const branchId = parseId(req.params.branchId, 'branch ID');
        await getCustomer(customerId); await getBranch(customerId, branchId);
        const { data, error } = await supabaseAdmin.from('customer_credit_limit_history').select('*').eq('customer_id', customerId).eq('branch_id', branchId).order('changed_at', { ascending: false }).order('id', { ascending: false });
        if (error) throw error;
        return res.json({ history: data ?? [] });
    } catch (e) { return sendError(res, e); }
});
