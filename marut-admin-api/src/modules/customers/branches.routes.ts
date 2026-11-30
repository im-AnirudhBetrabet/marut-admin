import { Router }                          from 'express';
import { z }                               from 'zod';
import { supabaseAdmin }                   from '../../config/supabase.js';
import { requireAdmin, requirePermission } from '../../middleware/require-admin.js';
import { HttpError, sendError }            from '../../utils/http.js';

export const branchesRouter = Router({ mergeParams: true });

const idSchema           = z.string().uuid();
const branchColumns      = 'id,customer_id,branch_name,status,created_at,updated_at,created_by,updated_by';

const createBranchSchema = z.object({
  branch_name: z.string().trim().min(1).max(200),
}).strict();

const updateBranchSchema = z.object({
  branch_name: z.string().trim().min(1).max(200),
}).strict();

const listQuerySchema = z.object({
  search   : z.string().trim().max(100).optional(),
  status   : z.enum(['active', 'inactive', 'archived']).optional(),
  page     : z.coerce.number().int().min(1).default(1),
  page_size: z.coerce.number().int().min(1).max(100).default(25),
}).strict();

function parseUuid(value: string | string[] | undefined, code: string, label: string): string {
  const parsed = idSchema.safeParse(value);
  if (!parsed.success) throw new HttpError(400, `A valid ${label} is required.`, code);
  return parsed.data;
}

function mapBranchError(error: { code?: string; message?: string }): never {
  const message = error.message ?? '';
  if (message.includes('CUSTOMER_NOT_FOUND')) {
    throw new HttpError(404, 'Customer not found.', 'CUSTOMER_NOT_FOUND');
  }
  if (message.includes('BRANCH_NOT_FOUND')) {
    throw new HttpError(404, 'Branch not found.', 'BRANCH_NOT_FOUND');
  }
  if (message.includes('BRANCH_ARCHIVED_READ_ONLY')) {
    throw new HttpError(409, 'Archived branches are read-only.', 'BRANCH_ARCHIVED_READ_ONLY');
  }
  if (message.includes('CUSTOMER_ARCHIVED_READ_ONLY')) {
    throw new HttpError(409, 'Archived customers cannot have new branches.', 'CUSTOMER_ARCHIVED_READ_ONLY');
  }
  if (message.includes('BRANCH_REQUIRES_BUSINESS_CUSTOMER')) {
    throw new HttpError(409, 'Only Business customers can have branches.', 'BRANCH_REQUIRES_BUSINESS_CUSTOMER');
  }
  if (message.includes('BRANCH_NAME_REQUIRED') || message.includes('BRANCH_NAME_TOO_LONG') || message.includes('BRANCH_CHANGES_REQUIRED') || message.includes('BRANCH_FIELDS_INVALID') || message.includes('BRANCH_CUSTOMER_ID_REQUIRED') || message.includes('BRANCH_ID_REQUIRED') || message.includes('BRANCH_ACTOR_REQUIRED')) {
    throw new HttpError(400, 'The branch data is invalid.', 'INVALID_BRANCH_DATA');
  }
  if (message.includes('BRANCH_LIFECYCLE_TRANSITION_NOT_ALLOWED') || message.includes('BRANCH_ARCHIVED_STATUS_TERMINAL')) {
    throw new HttpError(409, 'The requested branch lifecycle transition is not allowed.', 'INVALID_BRANCH_LIFECYCLE_TRANSITION');
  }
  if (message.includes('LIFECYCLE_REASON_REQUIRED')) {
    throw new HttpError(400, 'A reason is required for a lifecycle change.', 'LIFECYCLE_REASON_REQUIRED');
  }
  if (error.code === '42501' || message.includes('ADMIN_PERMISSION_DENIED')) {
    throw new HttpError(403, 'You do not have permission to perform this operation.', 'INSUFFICIENT_PERMISSION');
  }
  if (error.code === '23505') {
    throw new HttpError(409, 'A branch with this name already exists under this customer.', 'BRANCH_NAME_CONFLICT');
  }
  if (error.code === '23503') {
    throw new HttpError(409, 'A referenced customer or branch record does not exist or is still in use.', 'BRANCH_REFERENCE_CONFLICT');
  }
  if (error.code === '23514') {
    throw new HttpError(409, 'The branch change violates a database integrity rule.', 'BRANCH_INTEGRITY_VIOLATION');
  }
  throw new Error(message || 'Branch database operation failed.');
}

async function getBranch(customerId: string, branchId: string) {
  const { data, error } = await supabaseAdmin.from('customer_branches').select(branchColumns).eq('customer_id', customerId).eq('id', branchId).maybeSingle();
  if (error) {
    throw error;
  }
  if (!data) {
    throw new HttpError(404, 'Branch not found.', 'BRANCH_NOT_FOUND');
  }
  return data;
}

branchesRouter.get('/', requireAdmin, async (req, res) => {
  try {
    await requirePermission(req, 'customers', 'view');
    const customerId = parseUuid(req.params.customerId, 'INVALID_CUSTOMER_ID', 'customer ID');
    const { data: parent, error: parentError } = await supabaseAdmin
      .from('customers').select('id').eq('id', customerId).maybeSingle();
    if (parentError) throw parentError;
    if (!parent) throw new HttpError(404, 'Customer not found.', 'CUSTOMER_NOT_FOUND');
    const filters = listQuerySchema.parse(req.query);
    const from = (filters.page - 1) * filters.page_size;
    const to = from + filters.page_size - 1;
    let query = supabaseAdmin.from('customer_branches').select(branchColumns, { count: 'exact' })
      .eq('customer_id', customerId).order('created_at', { ascending: false }).range(from, to);
    if (filters.status) query = query.eq('status', filters.status);
    if (filters.search) {
      const term = filters.search.replace(/[%,()\\_]/g, ' ').trim();
      if (term) query = query.ilike('branch_name', `%${term}%`);
    }
    const { data, error, count } = await query;
    if (error) throw error;
    return res.json({ branches: data ?? [], pagination: { page: filters.page, page_size: filters.page_size, total: count ?? 0, total_pages: Math.ceil((count ?? 0) / filters.page_size) } });
  } catch (error) { return sendError(res, error); }
});

branchesRouter.post('/', requireAdmin, async (req, res) => {
  try {
    await requirePermission(req, 'customers', 'manage');
    const customerId = parseUuid(req.params.customerId, 'INVALID_CUSTOMER_ID', 'customer ID');
    const body = createBranchSchema.parse(req.body);
    const { data, error } = await supabaseAdmin.rpc('create_customer_branch_with_activity', {
      p_customer_id: customerId,
      p_branch_name: body.branch_name,
      p_created_by: req.admin!.id,
    });
    if (error) mapBranchError(error);
    return res.status(201).json({ branch: data });
  } catch (error) { return sendError(res, error); }
});

branchesRouter.get('/:branchId', requireAdmin, async (req, res) => {
  try {
    await requirePermission(req, 'customers', 'view');
    const customerId = parseUuid(req.params.customerId, 'INVALID_CUSTOMER_ID', 'customer ID');
    const branchId = parseUuid(req.params.branchId, 'INVALID_BRANCH_ID', 'branch ID');
    return res.json({ branch: await getBranch(customerId, branchId) });
  } catch (error) { return sendError(res, error); }
});

branchesRouter.patch('/:branchId', requireAdmin, async (req, res) => {
  try {
    await requirePermission(req, 'customers', 'manage');
    const customerId = parseUuid(req.params.customerId, 'INVALID_CUSTOMER_ID', 'customer ID');
    const branchId = parseUuid(req.params.branchId, 'INVALID_BRANCH_ID', 'branch ID');
    await getBranch(customerId, branchId);
    const changes = updateBranchSchema.parse(req.body);
    const { data, error } = await supabaseAdmin.rpc('update_customer_branch_with_activity', {
      p_branch_id: branchId,
      p_changes: changes,
      p_updated_by: req.admin!.id,
    });
    if (error) mapBranchError(error);
    return res.json({ branch: data });
  } catch (error) { return sendError(res, error); }
});

branchesRouter.patch('/:branchId/lifecycle', requireAdmin, async (req, res) => {
  try {
    await requirePermission(req, 'customers', 'manage');
    const customerId = parseUuid(req.params.customerId, 'INVALID_CUSTOMER_ID', 'customer ID');
    const branchId = parseUuid(req.params.branchId, 'INVALID_BRANCH_ID', 'branch ID');
    await getBranch(customerId, branchId);
    const body = z.object({ status: z.enum(['active', 'inactive', 'archived']), reason: z.string().trim().min(1).max(1000) }).strict().parse(req.body);
    const { data, error } = await supabaseAdmin.rpc('transition_branch_lifecycle', {
      p_branch_id: branchId,
      p_new_status: body.status,
      p_reason: body.reason,
      p_changed_by: req.admin!.id,
    });
    if (error) mapBranchError(error);
    return res.json({ lifecycle: data, branch: await getBranch(customerId, branchId) });
  } catch (error) { return sendError(res, error); }
});
