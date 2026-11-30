import { Router }                          from 'express';
import { z }                               from 'zod';
import { supabaseAdmin }                   from '../../config/supabase.js';
import { requireAdmin, requirePermission } from '../../middleware/require-admin.js';
import { HttpError, sendError }            from '../../utils/http.js';

export const customerNotesRouter = Router({ mergeParams: true });
export const branchNotesRouter = Router({ mergeParams: true });
export const customerActivityRouter = Router({ mergeParams: true });
export const branchActivityRouter = Router({ mergeParams: true });

const uuid = z.string().uuid();
const noteBodySchema = z.object({ content: z.string().trim().min(1).max(10000) }).strict();
const noteListQuerySchema = z.object({
  include_deleted: z.enum(['true', 'false']).optional(),
  page: z.coerce.number().int().min(1).default(1),
  page_size: z.coerce.number().int().min(1).max(100).default(25),
}).strict();
const activityQuerySchema = z.object({
  activity_type: z.string().trim().min(1).max(50).optional(),
  branch_id: uuid.optional(),
  page: z.coerce.number().int().min(1).default(1),
  page_size: z.coerce.number().int().min(1).max(100).default(25),
}).strict();

function parseId(value: string | string[] | undefined, label: string): string {
  const normalized = Array.isArray(value) ? (value.length === 1 ? value[0] : undefined) : value;
  const parsed = uuid.safeParse(normalized);
  if (!parsed.success) throw new HttpError(400, `A valid ${label} is required.`, `INVALID_${label.toUpperCase().replaceAll(' ', '_')}`);
  return parsed.data;
}

function mapNoteError(error: { code?: string; message?: string }): never {
  const message = error.message ?? '';
  if (message.includes('CUSTOMER_NOT_FOUND')) throw new HttpError(404, 'Customer not found.', 'CUSTOMER_NOT_FOUND');
  if (message.includes('BRANCH_NOT_FOUND')) throw new HttpError(404, 'Branch not found for this customer.', 'BRANCH_NOT_FOUND');
  if (message.includes('CUSTOMER_NOTE_NOT_FOUND') || message.includes('BRANCH_NOTE_NOT_FOUND')) throw new HttpError(404, 'Note not found.', 'NOTE_NOT_FOUND');
  if (message.includes('CUSTOMER_ARCHIVED_READ_ONLY') || message.includes('BRANCH_ARCHIVED_READ_ONLY')) throw new HttpError(409, 'Archived records are read-only.', 'ARCHIVED_RECORD_READ_ONLY');
  if (message.includes('CUSTOMER_NOTE_EDIT_FORBIDDEN') || message.includes('BRANCH_NOTE_EDIT_FORBIDDEN') || message.includes('CUSTOMER_NOTE_DELETE_OWNER_ONLY') || message.includes('BRANCH_NOTE_DELETE_OWNER_ONLY') || error.code === '42501') {
    throw new HttpError(403, 'You do not have permission to perform this note operation.', 'NOTE_PERMISSION_DENIED');
  }
  if (message.includes('NOTE_TOO_LONG')) throw new HttpError(400, 'Note content cannot exceed 10,000 characters.', 'NOTE_TOO_LONG');
  if (message.includes('NOTE_ARGUMENT_REQUIRED')) throw new HttpError(400, 'Note content is required.', 'NOTE_CONTENT_REQUIRED');
  if (['22023', '23502', '22P02'].includes(error.code ?? '')) throw new HttpError(400, 'The note data is invalid.', 'INVALID_NOTE_DATA');
  throw new Error(message || 'Customer note operation failed.');
}

async function rpc<T>(name: string, args: Record<string, unknown>): Promise<T> {
  const { data, error } = await supabaseAdmin.rpc(name, args);
  if (error) mapNoteError(error);
  return data as T;
}

async function assertCustomer(customerId: string) {
  const { data, error } = await supabaseAdmin.from('customers').select('id,status').eq('id', customerId).maybeSingle();
  if (error) throw error;
  if (!data) throw new HttpError(404, 'Customer not found.', 'CUSTOMER_NOT_FOUND');
  return data;
}

async function assertBranch(customerId: string, branchId: string) {
  const { data, error } = await supabaseAdmin.from('customer_branches').select('id,customer_id,status').eq('id', branchId).eq('customer_id', customerId).maybeSingle();
  if (error) throw error;
  if (!data) throw new HttpError(404, 'Branch not found for this customer.', 'BRANCH_NOT_FOUND');
  return data;
}

async function attachAuthors<T extends { created_by: string; updated_by?: string | null; deleted_by?: string | null }>(rows: T[]) {
  const ids = [...new Set(rows.flatMap(row => [row.created_by, row.updated_by, row.deleted_by].filter((id): id is string => Boolean(id))))];
  if (!ids.length) return rows.map(row => ({ ...row, author: null, updated_by_admin: null, deleted_by_admin: null }));
  const { data, error } = await supabaseAdmin.from('admin_users').select('id,display_name,role').in('id', ids);
  if (error) throw error;
  const byId = Object.fromEntries((data ?? []).map(admin => [admin.id, admin]));
  return rows.map(row => ({ ...row, author: byId[row.created_by] ?? null, updated_by_admin: row.updated_by ? byId[row.updated_by] ?? null : null, deleted_by_admin: row.deleted_by ? byId[row.deleted_by] ?? null : null }));
}

async function listNotes(table: 'customer_internal_notes' | 'branch_internal_notes', ownerColumn: 'customer_id' | 'branch_id', ownerId: string, query: z.infer<typeof noteListQuerySchema>, includeDeleted: boolean) {
  const from = (query.page - 1) * query.page_size;
  let request = supabaseAdmin.from(table).select('*', { count: 'exact' }).eq(ownerColumn, ownerId).order('created_at', { ascending: false }).range(from, from + query.page_size - 1);
  if (!includeDeleted) request = request.is('deleted_at', null);
  const { data, error, count } = await request;
  if (error) throw error;
  const notes = await attachAuthors((data ?? []) as Array<{ created_by: string; updated_by?: string | null; deleted_by?: string | null }>);
  return { notes, pagination: { page: query.page, page_size: query.page_size, total: count ?? 0, total_pages: Math.ceil((count ?? 0) / query.page_size) } };
}

async function listActivity(customerId: string, branchId: string | null, query: z.infer<typeof activityQuerySchema>) {
  const from = (query.page - 1) * query.page_size;
  let request = supabaseAdmin.from('customer_activity_log')
    .select('id,customer_id,branch_id,activity_type,activity_action,entity_type,entity_id,description,metadata,actor_id,actor_type,occurred_at,created_at', { count: 'exact' })
    .eq('customer_id', customerId)
    .order('occurred_at', { ascending: false })
    .order('id', { ascending: false })
    .range(from, from + query.page_size - 1);
  if (branchId) request = request.eq('branch_id', branchId);
  else if (query.branch_id) request = request.eq('branch_id', query.branch_id);
  if (query.activity_type) request = request.eq('activity_type', query.activity_type);
  const { data, error, count } = await request;
  if (error) throw error;
  const actorIds = [...new Set((data ?? []).map(item => item.actor_id).filter((id): id is string => Boolean(id)))];
  const actorsResult = actorIds.length
    ? await supabaseAdmin.from('admin_users').select('id,display_name,role').in('id', actorIds)
    : { data: [], error: null };
  if (actorsResult.error) throw actorsResult.error;
  const actors = Object.fromEntries((actorsResult.data ?? []).map(actor => [actor.id, actor]));
  const activities = (data ?? []).map(item => ({ ...item, actor: item.actor_id ? actors[item.actor_id] ?? null : null }));
  return { activities, pagination: { page: query.page, page_size: query.page_size, total: count ?? 0, total_pages: Math.ceil((count ?? 0) / query.page_size) } };
}

// Customer-level internal notes.
customerNotesRouter.get('/', requireAdmin, async (req, res) => {
  try {
    await requirePermission(req, 'customers', 'view');
    const customerId = parseId(req.params.customerId, 'customer ID');
    await assertCustomer(customerId);
    const query = noteListQuerySchema.parse(req.query);
    const includeDeleted = query.include_deleted === 'true';
    if (includeDeleted && req.admin!.role !== 'owner') throw new HttpError(403, 'Only Owners can view deleted internal notes.', 'NOTE_HISTORY_OWNER_ONLY');
    return res.json({ customer_id: customerId, ...(await listNotes('customer_internal_notes', 'customer_id', customerId, query, includeDeleted)) });
  } catch (error) { return sendError(res, error); }
});
customerNotesRouter.post('/', requireAdmin, async (req, res) => {
  try {
    await requirePermission(req, 'customers', 'manage');
    const customerId = parseId(req.params.customerId, 'customer ID');
    const body = noteBodySchema.parse(req.body);
    const note = await rpc('create_customer_internal_note', { p_customer_id: customerId, p_content: body.content, p_actor_id: req.admin!.id });
    return res.status(201).json({ note });
  } catch (error) { return sendError(res, error); }
});
customerNotesRouter.patch('/:noteId', requireAdmin, async (req, res) => {
  try {
    await requirePermission(req, 'customers', 'manage');
    const noteId = parseId(req.params.noteId, 'note ID');
    const body = noteBodySchema.parse(req.body);
    const customerId = parseId(req.params.customerId, 'customer ID');
    const { data: existing, error: lookupError } = await supabaseAdmin.from('customer_internal_notes').select('id').eq('id', noteId).eq('customer_id', customerId).is('deleted_at', null).maybeSingle();
    if (lookupError) throw lookupError;
    if (!existing) throw new HttpError(404, 'Note not found for this customer.', 'NOTE_NOT_FOUND');
    const note = await rpc('update_customer_internal_note', { p_note_id: noteId, p_content: body.content, p_actor_id: req.admin!.id });
    return res.json({ note });
  } catch (error) { return sendError(res, error); }
});
customerNotesRouter.delete('/:noteId', requireAdmin, async (req, res) => {
  try {
    await requirePermission(req, 'customers', 'manage');
    const noteId = parseId(req.params.noteId, 'note ID');
    const customerId = parseId(req.params.customerId, 'customer ID');
    const { data: existing, error: lookupError } = await supabaseAdmin.from('customer_internal_notes').select('id').eq('id', noteId).eq('customer_id', customerId).is('deleted_at', null).maybeSingle();
    if (lookupError) throw lookupError;
    if (!existing) throw new HttpError(404, 'Note not found for this customer.', 'NOTE_NOT_FOUND');
    const note = await rpc('delete_customer_internal_note', { p_note_id: noteId, p_actor_id: req.admin!.id });
    return res.json({ note });
  } catch (error) { return sendError(res, error); }
});

// Branch-level internal notes.
branchNotesRouter.get('/', requireAdmin, async (req, res) => {
  try {
    await requirePermission(req, 'customers', 'view');
    const customerId = parseId(req.params.customerId, 'customer ID');
    const branchId = parseId(req.params.branchId, 'branch ID');
    await assertBranch(customerId, branchId);
    const query = noteListQuerySchema.parse(req.query);
    const includeDeleted = query.include_deleted === 'true';
    if (includeDeleted && req.admin!.role !== 'owner') throw new HttpError(403, 'Only Owners can view deleted internal notes.', 'NOTE_HISTORY_OWNER_ONLY');
    return res.json({ customer_id: customerId, branch_id: branchId, ...(await listNotes('branch_internal_notes', 'branch_id', branchId, query, includeDeleted)) });
  } catch (error) { return sendError(res, error); }
});
branchNotesRouter.post('/', requireAdmin, async (req, res) => {
  try {
    await requirePermission(req, 'customers', 'manage');
    const customerId = parseId(req.params.customerId, 'customer ID');
    const branchId = parseId(req.params.branchId, 'branch ID');
    await assertBranch(customerId, branchId);
    const body = noteBodySchema.parse(req.body);
    const note = await rpc('create_branch_internal_note', { p_branch_id: branchId, p_content: body.content, p_actor_id: req.admin!.id });
    return res.status(201).json({ note });
  } catch (error) { return sendError(res, error); }
});
branchNotesRouter.patch('/:noteId', requireAdmin, async (req, res) => {
  try {
    await requirePermission(req, 'customers', 'manage');
    const customerId = parseId(req.params.customerId, 'customer ID');
    const branchId = parseId(req.params.branchId, 'branch ID');
    await assertBranch(customerId, branchId);
    const noteId = parseId(req.params.noteId, 'note ID');
    const body = noteBodySchema.parse(req.body);
    const { data: existing, error: lookupError } = await supabaseAdmin.from('branch_internal_notes').select('id').eq('id', noteId).eq('branch_id', branchId).is('deleted_at', null).maybeSingle();
    if (lookupError) throw lookupError;
    if (!existing) throw new HttpError(404, 'Note not found for this branch.', 'NOTE_NOT_FOUND');
    const note = await rpc('update_branch_internal_note', { p_note_id: noteId, p_content: body.content, p_actor_id: req.admin!.id });
    return res.json({ note });
  } catch (error) { return sendError(res, error); }
});
branchNotesRouter.delete('/:noteId', requireAdmin, async (req, res) => {
  try {
    await requirePermission(req, 'customers', 'manage');
    const customerId = parseId(req.params.customerId, 'customer ID');
    const branchId = parseId(req.params.branchId, 'branch ID');
    await assertBranch(customerId, branchId);
    const noteId = parseId(req.params.noteId, 'note ID');
    const { data: existing, error: lookupError } = await supabaseAdmin.from('branch_internal_notes').select('id').eq('id', noteId).eq('branch_id', branchId).is('deleted_at', null).maybeSingle();
    if (lookupError) throw lookupError;
    if (!existing) throw new HttpError(404, 'Note not found for this branch.', 'NOTE_NOT_FOUND');
    const note = await rpc('delete_branch_internal_note', { p_note_id: noteId, p_actor_id: req.admin!.id });
    return res.json({ note });
  } catch (error) { return sendError(res, error); }
});

// Unified customer timeline includes customer-level and branch-level events.
customerActivityRouter.get('/', requireAdmin, async (req, res) => {
  try {
    await requirePermission(req, 'customers', 'view');
    const customerId = parseId(req.params.customerId, 'customer ID');
    await assertCustomer(customerId);
    const query = activityQuerySchema.parse(req.query);
    if (query.branch_id) await assertBranch(customerId, query.branch_id);
    return res.json({ customer_id: customerId, ...(await listActivity(customerId, null, query)) });
  } catch (error) { return sendError(res, error); }
});

// Branch timeline is the same event stream restricted to that branch.
branchActivityRouter.get('/', requireAdmin, async (req, res) => {
  try {
    await requirePermission(req, 'customers', 'view');
    const customerId = parseId(req.params.customerId, 'customer ID');
    const branchId = parseId(req.params.branchId, 'branch ID');
    await assertBranch(customerId, branchId);
    const query = activityQuerySchema.omit({ branch_id: true }).parse(req.query);
    return res.json({ customer_id: customerId, branch_id: branchId, ...(await listActivity(customerId, branchId, query)) });
  } catch (error) { return sendError(res, error); }
});
