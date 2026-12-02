import { Router, type Request }            from 'express';
import { z }                               from 'zod';
import { supabaseAdmin }                   from '../../../config/supabase.js';
import { requireAdmin, requirePermission } from '../../../middleware/require-admin.js';
import { HttpError, sendError }            from '../../../utils/http.js';

type Entity = 'customer_contact' | 'branch_contact' | 'customer_address' | 'branch_address';
type OwnerKind = 'customer' | 'branch';

const uuid            = z.string().uuid();
const listQuerySchema = z.object({ include_deleted: z.enum(['true', 'false']).optional() }).strict();
const contactFields   = {
  name       : z.string().trim().min(1).max(200),
  designation: z.string().trim().min(1).max(200).nullable().optional(),
  phone      : z.string().trim().min(1).max(50).nullable().optional(),
  email      : z.string().trim().min(1).max(254).email().nullable().optional(),
  purpose    : z.enum(['general', 'orders', 'accounts', 'other']).optional(),
  is_primary: z.boolean().optional(),
};

const addressFields = {
  address_label      : z.enum(['head_office', 'billing', 'delivery', 'warehouse', 'other']),
  address_line_1     : z.string().trim().min(1).max(300),
  address_line_2     : z.string().trim().min(1).max(300).nullable().optional(),
  area_locality      : z.string().trim().min(1).max(200).nullable().optional(),
  city               : z.string().trim().min(1).max(120),
  state              : z.string().trim().min(1).max(120),
  pin_code           : z.string().trim().min(1).max(20),
  country            : z.string().trim().min(1).max(120),
  landmark           : z.string().trim().min(1).max(200).nullable().optional(),
  instructions       : z.string().trim().min(1).max(1000).nullable().optional(),
  is_default_billing : z.boolean().optional(),
  is_default_delivery: z.boolean().optional(),
};
const contactCreate     = z.object({ name: contactFields.name, designation: contactFields.designation, phone: contactFields.phone, email: contactFields.email, purpose: contactFields.purpose, is_primary: contactFields.is_primary }).strict();
const contactPatchShape = {
  name       : contactFields.name.optional(),
  designation: contactFields.designation,
  phone      : contactFields.phone,
  email      : contactFields.email,
  purpose    : contactFields.purpose,
  is_primary : contactFields.is_primary,
};
const contactPatch  = z.object(contactPatchShape).strict().refine((v) => Object.keys(v).length > 0, 'At least one field is required.');
// WhatsApp is part of the Customer contact contract only, not Branch contacts.
const customerWhatsapp      = z.string().trim().min(1).max(50).nullable().optional();
const customerContactCreate = z.object({
  name: contactFields.name, designation: contactFields.designation,
  phone: contactFields.phone, whatsapp: customerWhatsapp, email: contactFields.email,
  purpose: contactFields.purpose, is_primary: contactFields.is_primary,
}).strict();
const customerContactPatch = z.object({
  ...contactPatchShape, whatsapp: customerWhatsapp,
}).strict().refine((v) => Object.keys(v).length > 0, 'At least one field is required.');

const addressCreate = z.object(addressFields).strict();
const addressPatch  = z.object({
  address_label      : addressFields.address_label.optional(), 
  address_line_1     : addressFields.address_line_1.optional(),
  address_line_2     : addressFields.address_line_2, 
  area_locality      : addressFields.area_locality,
  city               : addressFields.city.optional(), 
  state              : addressFields.state.optional(), 
  pin_code           : addressFields.pin_code.optional(),
  country            : addressFields.country.optional(), 
  landmark           : addressFields.landmark, 
  instructions       : addressFields.instructions,
  is_default_billing : addressFields.is_default_billing, 
  is_default_delivery: addressFields.is_default_delivery,
}).strict().refine((v) => Object.keys(v).length > 0, 'At least one field is required.');

function parseId(value: string | string[] | undefined, label: string): string {
  const result = uuid.safeParse(value);
  if (!result.success) {
    throw new HttpError(400, `A valid ${label} is required.`, `INVALID_${label.toUpperCase().replaceAll(' ', '_')}`);
  }
  return result.data;
}
function mapError(error: { code?: string; message?: string }): never {
  const m = error.message ?? '';
  if (m.includes('CUSTOMER_NOT_FOUND')) {
    throw new HttpError(404, 'Customer not found.', 'CUSTOMER_NOT_FOUND');
  }
  if (m.includes('BRANCH_NOT_FOUND')) {
    throw new HttpError(404, 'Branch not found.', 'BRANCH_NOT_FOUND');
  }
  if (m.includes('CONTACT_ADDRESS_NOT_FOUND')) {
    throw new HttpError(404, 'Contact or address not found.', 'CONTACT_ADDRESS_NOT_FOUND');
  }
  if (m.includes('CUSTOMER_ARCHIVED_READ_ONLY')) {
    throw new HttpError(409, 'Archived customers are read-only.', 'CUSTOMER_ARCHIVED_READ_ONLY');
  }
  if (m.includes('BRANCH_ARCHIVED_READ_ONLY')) {
    throw new HttpError(409, 'Archived branches are read-only.', 'BRANCH_ARCHIVED_READ_ONLY');
  }
  if (m.includes('CONTACT_ADDRESS_DELETED_READ_ONLY')) {
    throw new HttpError(409, 'Deleted records must be restored before editing.', 'CONTACT_ADDRESS_DELETED_READ_ONLY');
  }
  if (m.includes('ADMIN_PERMISSION_DENIED') || error.code === '42501') {
    throw new HttpError(403, 'You do not have permission to perform this operation.', 'INSUFFICIENT_PERMISSION');
  }
  if (m.includes('CONTACT_ADDRESS_FIELDS_INVALID') || m.includes('CONTACT_ADDRESS_DATA_EMPTY') || m.includes('CONTACT_ADDRESS_DATA_INVALID') || m.includes('CONTACT_ADDRESS_ACTION_INVALID') || m.includes('CONTACT_ADDRESS_ENTITY_INVALID') || m.includes('CONTACT_ADDRESS_REQUIRED_ARGUMENT_MISSING') || m.includes('CONTACT_ADDRESS_RECORD_ID_REQUIRED') || m.includes('CONTACT_ADDRESS_RECORD_ID_NOT_ALLOWED')) {
    throw new HttpError(400, 'The contact or address data is invalid.', 'INVALID_CONTACT_ADDRESS_DATA');
  }
  if (error.code === '23505') {
    throw new HttpError(409, 'Another active record already holds this primary/default designation.', 'PRIMARY_OR_DEFAULT_CONFLICT');
  }
  if (error.code === '23514') {
    throw new HttpError(409, 'The operation conflicts with a record lifecycle or integrity rule.', 'CONTACT_ADDRESS_INTEGRITY_CONFLICT');
  }
  if (error.code === '23503') {
    throw new HttpError(409, 'A referenced record does not exist or is still in use.', 'CONTACT_ADDRESS_REFERENCE_CONFLICT');
  }
  if (error.code === '23502' || error.code === '22P02' || error.code === '22001' || error.code === '22P05') {
    throw new HttpError(400, 'A required field is missing or a field value is invalid.', 'INVALID_CONTACT_ADDRESS_DATA');
  }
  throw new Error(m || 'Contact/address database operation failed.');
}

function makeRouter(entity: Entity, ownerKind: OwnerKind, table: string, isContact: boolean): Router {
  const router      = Router({ mergeParams: true });
  const ownerParam  = ownerKind === 'customer' ? 'customerId' : 'branchId';
  const ownerColumn = ownerKind === 'customer' ? 'customer_id' : 'branch_id';
  const columns     = isContact ? (entity === 'customer_contact' ? `id,${ownerColumn},name,designation,phone,whatsapp,email,purpose,is_primary,created_at,updated_at,created_by,updated_by,deleted_at,deleted_by` : `id,${ownerColumn},name,designation,phone,email,purpose,is_primary,created_at,updated_at,created_by,updated_by,deleted_at,deleted_by`) : `id,${ownerColumn},address_label,address_line_1,address_line_2,area_locality,city,state,pin_code,country,landmark,instructions,is_default_billing,is_default_delivery,created_at,updated_at,created_by,updated_by,deleted_at,deleted_by`;
  const parseOwner  = (req: Request) => parseId(req.params[ownerParam], ownerKind === 'customer' ? 'customer ID' : 'branch ID');
  async function assertCustomerExists(customerId: string) {
    const { data, error } = await supabaseAdmin.from('customers').select('id').eq('id', customerId).maybeSingle();
    if (error) {
      throw error;
    }
    if (!data) {
      throw new HttpError(404, 'Customer not found.', 'CUSTOMER_NOT_FOUND');
    }
  }
  async function assertNestedBranch(req: Request, branchId: string) {
    if (ownerKind !== 'branch') return;
    const customerId = parseId(req.params.customerId, 'customer ID');
    const { data, error } = await supabaseAdmin.from('customer_branches').select('id')
      .eq('id', branchId).eq('customer_id', customerId).maybeSingle();
    if (error) throw error;
    if (!data) throw new HttpError(404, 'Branch not found under this customer.', 'BRANCH_NOT_FOUND');
  }
  async function mutate(ownerId: string, action: string, recordId: string | null, data: unknown, actorId: string) {
    const { data: result, error } = await supabaseAdmin.rpc('mutate_customer_contact_address', {
      p_entity: entity, p_action: action, p_owner_id: ownerId, p_record_id: recordId,
      p_data: data, p_actor_id: actorId,
    });
    if (error) mapError(error);
    return result;
  }
  router.get('/', requireAdmin, async (req, res) => {
    try {
      await requirePermission(req, 'customers', 'view');
      const ownerId = parseOwner(req);
      if (ownerKind === 'customer') await assertCustomerExists(ownerId);
      await assertNestedBranch(req, ownerId);
      const parsedQuery = listQuerySchema.safeParse(req.query);
      if (!parsedQuery.success) throw new HttpError(400, 'Query parameters are invalid.', 'VALIDATION_ERROR');
      const includeDeleted = parsedQuery.data.include_deleted === 'true';
      let query = supabaseAdmin.from(table).select(columns).eq(ownerColumn, ownerId).order('created_at', { ascending: false });
      if (!includeDeleted) query = query.is('deleted_at', null);
      const { data, error } = await query;
      if (error) throw error;
      return res.json({ [isContact ? 'contacts' : 'addresses']: data ?? [] });
    } catch (error) { return sendError(res, error); }
  });
  router.post('/', requireAdmin, async (req, res) => {
    try {
      await requirePermission(req, 'customers', 'manage');
      const ownerId = parseOwner(req);
      await assertNestedBranch(req, ownerId);
      const body = (isContact ? (entity === 'customer_contact' ? customerContactCreate : contactCreate) : addressCreate).parse(req.body);
      const result = await mutate(ownerId, 'create', null, body, req.admin!.id);
      return res.status(201).json({ [isContact ? 'contact' : 'address']: result });
    } catch (error) { return sendError(res, error); }
  });
  router.patch('/:recordId', requireAdmin, async (req, res) => {
    try {
      await requirePermission(req, 'customers', 'manage');
      const ownerId = parseOwner(req); const recordId = parseId(req.params.recordId, 'record ID');
      await assertNestedBranch(req, ownerId);
      const body = (isContact ? (entity === 'customer_contact' ? customerContactPatch : contactPatch) : addressPatch).parse(req.body);
      const result = await mutate(ownerId, 'update', recordId, body, req.admin!.id);
      return res.json({ [isContact ? 'contact' : 'address']: result });
    } catch (error) { return sendError(res, error); }
  });
  router.delete('/:recordId', requireAdmin, async (req, res) => {
    try {
      await requirePermission(req, 'customers', 'manage');
      const ownerId = parseOwner(req); const recordId = parseId(req.params.recordId, 'record ID');
      await assertNestedBranch(req, ownerId);
      const result = await mutate(ownerId, 'delete', recordId, {}, req.admin!.id);
      return res.json({ [isContact ? 'contact' : 'address']: result });
    } catch (error) { return sendError(res, error); }
  });
  router.post('/:recordId/restore', requireAdmin, async (req, res) => {
    try {
      await requirePermission(req, 'customers', 'manage');
      const ownerId = parseOwner(req); const recordId = parseId(req.params.recordId, 'record ID');
      await assertNestedBranch(req, ownerId);
      const result = await mutate(ownerId, 'restore', recordId, {}, req.admin!.id);
      return res.json({ [isContact ? 'contact' : 'address']: result });
    } catch (error) { return sendError(res, error); }
  });
  return router;
}

export const customerContactsRouter  = makeRouter('customer_contact', 'customer', 'customer_contacts', true);
export const branchContactsRouter    = makeRouter('branch_contact', 'branch', 'branch_contacts', true);
export const customerAddressesRouter = makeRouter('customer_address', 'customer', 'customer_addresses', false);
export const branchAddressesRouter   = makeRouter('branch_address', 'branch', 'branch_addresses', false);
