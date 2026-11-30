import { Router }                                                     from 'express';
import { z }                                                          from 'zod';
import { supabaseAdmin }                                              from '../../config/supabase.js';
import { requireAdmin, requireGranularPermission, requirePermission } from '../../middleware/require-admin.js';
import { HttpError, sendError }                                       from '../../utils/http.js';

export const relationshipTypesRouter     = Router();
export const customerRelationshipsRouter = Router({ mergeParams: true });

const uuid         = z.string().uuid();
const createSchema = z.object({
  related_customer_id : uuid,
  relationship_type_id: uuid,
  // Required only for directional types; the database validates the pairing.
  current_customer_role: z.enum(['parent', 'subsidiary']).nullable().optional(),
}).strict();
const relationshipTypesQuerySchema = z.object({
  include_inactive: z.enum(['true', 'false']).optional(),
}).strict();
const relationshipsQuerySchema = z.object({
  include_deleted: z.enum(['true', 'false']).optional(),
}).strict();

function parseId(value: string | string[] | undefined, label: string): string {
    const normalized = Array.isArray(value) ? (value.length === 1 ? value[0] : undefined) : value;
    const parsed = uuid.safeParse(normalized);
    if (!parsed.success) {
        throw new HttpError(400, `A valid ${label} is required.`, `INVALID_${label.toUpperCase().replaceAll(' ', '_')}`);
    }
    return parsed.data;
}

function mapRelationshipError(error: { code?: string; message?: string }): never {
    const message = error.message ?? '';
    if (message.includes('CUSTOMER_NOT_FOUND')) {
        throw new HttpError(404, 'Customer not found.', 'CUSTOMER_NOT_FOUND');
    }
    if (message.includes('RELATED_CUSTOMER_NOT_FOUND')) {
        throw new HttpError(404, 'Related customer not found.', 'RELATED_CUSTOMER_NOT_FOUND');
    }
    if (message.includes('CUSTOMER_RELATIONSHIP_TYPE_NOT_FOUND')) {
        throw new HttpError(404, 'Relationship type not found.', 'RELATIONSHIP_TYPE_NOT_FOUND');
    }
    if (message.includes('CUSTOMER_RELATIONSHIP_NOT_FOUND')) {
        throw new HttpError(404, 'Relationship not found for this customer.', 'RELATIONSHIP_NOT_FOUND');
    }
    if (message.includes('CUSTOMER_RELATIONSHIP_ALREADY_DELETED')) {
        throw new HttpError(409, 'This relationship has already been removed.', 'RELATIONSHIP_ALREADY_REMOVED');
    }
    if (message.includes('CUSTOMER_ARCHIVED_READ_ONLY')) {
        throw new HttpError(409, 'Relationships cannot be changed while either customer is archived.', 'CUSTOMER_ARCHIVED_READ_ONLY');
    }
    if (message.includes('CUSTOMER_RELATIONSHIP_TYPE_MUST_BE_ACTIVE')) {
        throw new HttpError(409, 'Inactive relationship types cannot be assigned.', 'RELATIONSHIP_TYPE_INACTIVE');
    }
    if (message.includes('CUSTOMER_PARENT_SUBSIDIARY_CYCLE_NOT_ALLOWED')) {
        throw new HttpError(409, 'This parent/subsidiary relationship would create a hierarchy cycle.', 'RELATIONSHIP_CYCLE_NOT_ALLOWED');
    }
    if (message.includes('CUSTOMER_RELATIONSHIP_CANNOT_SELF_LINK')) {
        throw new HttpError(400, 'A customer cannot be related to itself.', 'RELATIONSHIP_SELF_LINK_NOT_ALLOWED');
    }
    if (message.includes('CUSTOMER_RELATIONSHIP_DIRECTION_REQUIRED') || message.includes('CUSTOMER_RELATIONSHIP_DIRECTION_NOT_ALLOWED') || message.includes('CUSTOMER_RELATIONSHIP_DIRECTION_UNSUPPORTED') || message.includes('CUSTOMER_RELATIONSHIP_ARGUMENT_REQUIRED')) {
        throw new HttpError(400, 'The relationship details are invalid.', 'INVALID_RELATIONSHIP_DATA');
    }
    if (message.includes('ADMIN_GRANULAR_PERMISSION_DENIED') || message.includes('ADMIN_PERMISSION_DENIED') || error.code === '42501') {
        throw new HttpError(403, 'You do not have permission to manage customer relationships.', 'INSUFFICIENT_GRANULAR_PERMISSION');
    }
    if (error.code === '23505') {
        throw new HttpError(409, 'This relationship already exists.', 'RELATIONSHIP_ALREADY_EXISTS');
    }
    if (error.code === '23514') {
        throw new HttpError(409, 'The relationship conflicts with a database integrity rule.', 'RELATIONSHIP_INTEGRITY_CONFLICT');
    }
    if (error.code === '23503') {
        throw new HttpError(409, 'A referenced customer or relationship type is unavailable.', 'RELATIONSHIP_REFERENCE_CONFLICT');
    }
    if (['22P02', '22023', '23502'].includes(error.code ?? '')) {
        throw new HttpError(400, 'The relationship details are invalid.', 'INVALID_RELATIONSHIP_DATA');
    }
    throw new Error(message || 'Customer relationship operation failed.');
}

async function getCustomer(customerId: string) {
    const { data, error } = await supabaseAdmin.from('customers').select('id,customer_code,customer_type,first_name,middle_name,last_name,business_name,status').eq('id', customerId).maybeSingle();
    if (error) {
        throw error;
    }
    if (!data) {
        throw new HttpError(404, 'Customer not found.', 'CUSTOMER_NOT_FOUND');
    }
    return data;
}

async function rpc(name: string, args: Record<string, unknown>) {
    const { data, error } = await supabaseAdmin.rpc(name, args);
    if (error) {
        mapRelationshipError(error);
    }
    return data;
}

function customerLabel(customer: {
    customer_code: string; customer_type: string; first_name: string | null;
    middle_name: string | null; last_name: string | null; business_name: string | null;
}) {
    const name = customer.customer_type === 'individual' ? [customer.first_name, customer.middle_name, customer.last_name].filter(Boolean).join(' ') : customer.business_name;
    return { ...customer, display_name: name, label: `${name ?? 'Customer'} (${customer.customer_code})` };
}

relationshipTypesRouter.get('/', requireAdmin, async (req, res) => {
    try {
        await requirePermission(req, 'customers', 'view');
        const queryParams     = relationshipTypesQuerySchema.parse(req.query);
        const includeInactive = queryParams.include_inactive === 'true';
        let query             = supabaseAdmin.from('customer_relationship_types').select('id,name,relationship_code,is_directional,is_active,created_at,updated_at').order('name', { ascending: true });
        if (!includeInactive) {
            query = query.eq('is_active', true);
        }
        const { data, error } = await query;
        if (error) {
            throw error;
        }
        return res.json({ relationship_types: data ?? [] });
    } catch (error) { return sendError(res, error); }
});

customerRelationshipsRouter.get('/', requireAdmin, async (req, res) => {
    try {
        await requirePermission(req, 'customers', 'view');
        const customerId = parseId(req.params.customerId, 'customer ID');
        await getCustomer(customerId);
        const queryParams = relationshipsQuerySchema.parse(req.query);

        let relationshipQuery = supabaseAdmin.from('customer_relationships')
            .select('id,relationship_type_id,customer_id_1,customer_id_2,created_at,created_by,deleted_at,deleted_by')
            .or(`customer_id_1.eq.${customerId},customer_id_2.eq.${customerId}`)
            .order('created_at', { ascending: false });
        if (queryParams.include_deleted !== 'true') {
            relationshipQuery = relationshipQuery.is('deleted_at', null);
        }
        const { data: relationships, error } = await relationshipQuery;
        if (error) {
            throw error;
        }

        const rows       = relationships ?? [];
        const typeIds    = [...new Set(rows.map(row => row.relationship_type_id))];
        const relatedIds = [...new Set(rows.map(row => row.customer_id_1 === customerId ? row.customer_id_2 : row.customer_id_1))];
        const [typesResult, customersResult] = await Promise.all([
            typeIds.length ? supabaseAdmin.from('customer_relationship_types').select('id,name,relationship_code,is_directional,is_active').in('id', typeIds) : Promise.resolve({ data: [], error: null }),
            relatedIds.length ? supabaseAdmin.from('customers').select('id,customer_code,customer_type,first_name,middle_name,last_name,business_name,status').in('id', relatedIds) : Promise.resolve({ data: [], error: null }),
        ]);
        if (typesResult.error) {
            throw typesResult.error;
        }
        if (customersResult.error) {
            throw customersResult.error;
        }
        const typeById = Object.fromEntries((typesResult.data ?? []).map(item => [item.id, item]));
        const customerById = Object.fromEntries((customersResult.data ?? []).map(item => [item.id, customerLabel(item)]));

        const result = rows.map(row => {
            const isCustomer1 = row.customer_id_1 === customerId;
            const relatedCustomerId = isCustomer1 ? row.customer_id_2 : row.customer_id_1;
            return {
                ...row,
                related_customer: customerById[relatedCustomerId] ?? null,
                relationship_type: typeById[row.relationship_type_id] ?? null,
                current_customer_role: typeById[row.relationship_type_id]?.is_directional
                    ? (isCustomer1 ? 'parent' : 'subsidiary') : null,
            };
        });
        return res.json({ customer_id: customerId, relationships: result });
    } catch (error) { return sendError(res, error); }
});

customerRelationshipsRouter.post('/', requireAdmin, async (req, res) => {
    try {
        await requirePermission(req, 'customers', 'manage');
        await requireGranularPermission(req, 'customers.relationships.manage');
        const customerId = parseId(req.params.customerId, 'customer ID');
        await getCustomer(customerId);
        const body         = createSchema.parse(req.body);
        const relationship = await rpc('create_customer_relationship_with_activity', {
            p_customer_id: customerId,
            p_related_customer_id: body.related_customer_id,
            p_relationship_type_id: body.relationship_type_id,
            p_current_customer_role: body.current_customer_role ?? null,
            p_actor_id: req.admin!.id,
        });
        return res.status(201).json({ relationship });
    } catch (error) { return sendError(res, error); }
});

customerRelationshipsRouter.delete('/:relationshipId', requireAdmin, async (req, res) => {
    try {
        await requirePermission(req, 'customers', 'manage');
        await requireGranularPermission(req, 'customers.relationships.manage');
        const customerId     = parseId(req.params.customerId, 'customer ID');
        const relationshipId = parseId(req.params.relationshipId, 'relationship ID');
        await getCustomer(customerId);
        const relationship = await rpc('delete_customer_relationship_with_activity', {
            p_customer_id: customerId,
            p_relationship_id: relationshipId,
            p_actor_id: req.admin!.id,
        });
        return res.json({ relationship });
    } catch (error) { return sendError(res, error); }
});
