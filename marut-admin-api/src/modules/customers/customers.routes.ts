import { Router }                          from 'express';
import { z }                               from 'zod';
import { supabaseAdmin }                   from '../../config/supabase.js';
import { requireAdmin, requirePermission } from '../../middleware/require-admin.js';
import { HttpError, sendError }            from '../../utils/http.js';

export const customersRouter = Router();

const idSchema              = z.string().uuid();
const customerColumns       = 'id,customer_code,customer_type,first_name,middle_name,last_name,business_name,legal_registered_name,business_classification_id,status,created_at,updated_at,created_by,updated_by';
const classificationColumns = 'id,name,is_active,created_at,updated_at';

const createIndividualSchema = z.object(
    {
    customer_type: z.literal('individual'),
    first_name   : z.string().trim().min(1).max(120),
    middle_name  : z.string().trim().min(1).max(120).nullable().optional(),
    last_name    : z.string().trim().min(1).max(120),
    }
).strict();
const createBusinessSchema = z.object(
    {
        customer_type             : z.literal('business'),
        business_name             : z.string().trim().min(1).max(200),
        legal_registered_name     : z.string().trim().min(1).max(200).nullable().optional(),
        business_classification_id: idSchema.nullable().optional(),
    }
).strict();

const updateIndividualSchema = z.object(
    {
        first_name: z.string().trim().min(1).max(120).optional(),
        middle_name: z.string().trim().min(1).max(120).nullable().optional(),
        last_name: z.string().trim().min(1).max(120).optional(),
    }
).strict().refine(value => Object.keys(value).length > 0, 'At least one editable field is required.');

const updateBusinessSchema = z.object({
  business_name: z.string().trim().min(1).max(200).optional(),
  legal_registered_name: z.string().trim().min(1).max(200).nullable().optional(),
}).strict().refine(value => Object.keys(value).length > 0, 'At least one editable field is required.');
const listQuerySchema = z.object({
  search: z.string().trim().max(100).optional(),
  type: z.enum(['individual', 'business']).optional(),
  status: z.enum(['active', 'inactive', 'archived']).optional(),
  classification_id: idSchema.optional(),
  page: z.coerce.number().int().min(1).default(1),
  page_size: z.coerce.number().int().min(1).max(100).default(25),
}).strict();

function parseId(value: string | string[] | undefined): string {
  const parsed = idSchema.safeParse(value);
  if (!parsed.success) throw new HttpError(400, 'A valid customer ID is required.', 'INVALID_CUSTOMER_ID');
  return parsed.data;
}

async function getCustomer(id: string) {
  const { data, error } = await supabaseAdmin.from('customers').select(customerColumns).eq('id', id).maybeSingle();
  if (error) throw error;
  if (!data) throw new HttpError(404, 'Customer not found.', 'CUSTOMER_NOT_FOUND');
  return data;
}

function mapCustomerError(error: { code?: string; message?: string }): never {
  const message = error.message ?? '';
  if (message.includes('BUSINESS_CLASSIFICATION_NOT_ACTIVE')) throw new HttpError(409, 'The selected business classification is inactive or unavailable.', 'BUSINESS_CLASSIFICATION_NOT_ACTIVE');
  if (message.includes('CUSTOMER_TYPE_IMMUTABLE')) throw new HttpError(409, 'Customer type cannot be changed after creation.', 'CUSTOMER_TYPE_IMMUTABLE');
  if (message.includes('CUSTOMER_CLASSIFICATION_IMMUTABLE')) throw new HttpError(409, 'Business classification cannot be changed after customer creation.', 'CUSTOMER_CLASSIFICATION_IMMUTABLE');
  if (message.includes('CUSTOMER_NOT_FOUND')) throw new HttpError(404, 'Customer not found.', 'CUSTOMER_NOT_FOUND');
  if (message.includes('CUSTOMER_ARCHIVED_READ_ONLY')) throw new HttpError(409, 'Archived customers are read-only.', 'CUSTOMER_ARCHIVED_READ_ONLY');
  if (message.includes('CUSTOMER_TYPE_INVALID') || message.includes('CUSTOMER_CLASSIFICATION_ID_INVALID') || message.includes('CUSTOMER_DATA_OBJECT_REQUIRED') || message.includes('CUSTOMER_CHANGES_REQUIRED') || message.includes('CUSTOMER_FIELDS_INVALID_FOR_TYPE') || message.includes('CUSTOMER_NAME_REQUIRED') || message.includes('CUSTOMER_ID_REQUIRED') || message.includes('CUSTOMER_ACTOR_REQUIRED')) throw new HttpError(400, 'The customer data is invalid.', 'INVALID_CUSTOMER_DATA');
  if (message.includes('CUSTOMER_LIFECYCLE_TRANSITION_NOT_ALLOWED') || message.includes('CUSTOMER_ARCHIVED_STATUS_TERMINAL')) throw new HttpError(409, 'The requested customer lifecycle transition is not allowed.', 'INVALID_CUSTOMER_LIFECYCLE_TRANSITION');
  if (message.includes('LIFECYCLE_REASON_REQUIRED')) throw new HttpError(400, 'A reason is required for a lifecycle change.', 'LIFECYCLE_REASON_REQUIRED');
  if (error.code === '42501' || message.includes('ADMIN_PERMISSION_DENIED')) throw new HttpError(403, 'You do not have permission to perform this operation.', 'INSUFFICIENT_PERMISSION');
  if (error.code === '23503') throw new HttpError(409, 'A referenced customer record does not exist or is still in use.', 'CUSTOMER_REFERENCE_CONFLICT');
  if (error.code === '23505') throw new HttpError(409, 'A customer record conflicts with an existing unique value.', 'CUSTOMER_UNIQUE_CONFLICT');
  if (error.code === '23514') throw new HttpError(409, 'The customer change violates a database integrity rule.', 'CUSTOMER_INTEGRITY_VIOLATION');
  throw new Error(message || 'Customer database operation failed.');
}

const classificationsQuerySchema = z.object({
  include_inactive: z.enum(['true', 'false']).optional(),
}).strict();

customersRouter.get('/classifications', requireAdmin, async (req, res) => {
  try {
    await requirePermission(req, 'customers', 'view');
    const queryFilters = classificationsQuerySchema.parse(req.query);
    const includeInactive = queryFilters.include_inactive === 'true';
    let query = supabaseAdmin.from('business_classifications').select(classificationColumns).order('name', { ascending: true });
    if (!includeInactive) query = query.eq('is_active', true);
    const { data, error } = await query;
    if (error) throw error;
    return res.json({ classifications: data ?? [] });
  } catch (error) { return sendError(res, error); }
});

customersRouter.get('/', requireAdmin, async (req, res) => {
  try {
    await requirePermission(req, 'customers', 'view');
    const filters = listQuerySchema.parse(req.query);
    const from = (filters.page - 1) * filters.page_size;
    const to = from + filters.page_size - 1;
    let query = supabaseAdmin.from('customers').select(customerColumns, { count: 'exact' }).order('created_at', { ascending: false }).range(from, to);
    if (filters.type) query = query.eq('customer_type', filters.type);
    if (filters.status) query = query.eq('status', filters.status);
    if (filters.classification_id) query = query.eq('business_classification_id', filters.classification_id);
    if (filters.search) {
      const term = filters.search.replace(/[%,()\\_]/g, ' ').trim();
      if (term) query = query.or(`customer_code.ilike.%${term}%,business_name.ilike.%${term}%,first_name.ilike.%${term}%,last_name.ilike.%${term}%`);
    }
    const { data, error, count } = await query;
    if (error) throw error;
    return res.json({ customers: data ?? [], pagination: { page: filters.page, page_size: filters.page_size, total: count ?? 0, total_pages: Math.ceil((count ?? 0) / filters.page_size) } });
  } catch (error) { return sendError(res, error); }
});

customersRouter.get('/:id', requireAdmin, async (req, res) => {
  try {
    await requirePermission(req, 'customers', 'view');
    return res.json({ customer: await getCustomer(parseId(req.params.id)) });
  } catch (error) { return sendError(res, error); }
});

customersRouter.post('/', requireAdmin, async (req, res) => {
  try {
    await requirePermission(req, 'customers', 'manage');
    const parsed = z.discriminatedUnion('customer_type', [createIndividualSchema, createBusinessSchema]).parse(req.body);
    const { data, error } = await supabaseAdmin.rpc('create_customer_with_activity', {
      p_customer_data: parsed,
      p_created_by: req.admin!.id,
    });
    if (error) mapCustomerError(error);
    return res.status(201).json({ customer: data });
  } catch (error) { return sendError(res, error); }
});

customersRouter.patch('/:id', requireAdmin, async (req, res) => {
  try {
    await requirePermission(req, 'customers', 'manage');
    const id = parseId(req.params.id);
    const current = await getCustomer(id);
    const changes = current.customer_type === 'individual' ? updateIndividualSchema.parse(req.body) : updateBusinessSchema.parse(req.body);
    const { data, error } = await supabaseAdmin.rpc('update_customer_with_activity', {
      p_customer_id: id,
      p_changes: changes,
      p_updated_by: req.admin!.id,
    });
    if (error) mapCustomerError(error);
    return res.json({ customer: data });
  } catch (error) { return sendError(res, error); }
});

customersRouter.patch('/:id/lifecycle', requireAdmin, async (req, res) => {
  try {
    await requirePermission(req, 'customers', 'manage');
    const id = parseId(req.params.id);
    const body = z.object({ status: z.enum(['active', 'inactive', 'archived']), reason: z.string().trim().min(1).max(1000) }).strict().parse(req.body);
    const { data, error } = await supabaseAdmin.rpc('transition_customer_lifecycle', { p_customer_id: id, p_new_status: body.status, p_reason: body.reason, p_changed_by: req.admin!.id });
    if (error) mapCustomerError(error);
    return res.json({ lifecycle: data, customer: await getCustomer(id) });
  } catch (error) { return sendError(res, error); }
});
