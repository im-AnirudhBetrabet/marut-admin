
import { Router }                         from 'express';
import {ADMIN_MODULES, PERMISSION_LEVELS} from '../config/permissions.js';
import { requireAdmin }                   from '../middleware/require-admin.js';
import { supabaseAdmin }                  from '../config/supabase.js';
import { sendError }                      from '../utils/http.js';

export const metaRouter = Router();

const GRANULAR_PERMISSIONS = [
  { key        : 'customers.credit_limits.manage', 
    label      : 'Manage credit limits', 
    description: 'Configure customer and branch credit limits.' 
  },
  { key        : 'customers.classifications.manage', 
    label      : 'Manage classifications', 
    description: 'Manage customer business classifications.' 
  },
  { key        : 'customers.relationships.manage', 
    label      : 'Manage relationships', 
    description: 'Manage relationships between customers.' 
  },
  { key        : 'customers.approve_lead_conversion',
    label      : 'Approve lead conversions',
    description: 'Review and approve staff-submitted lead-to-customer conversion requests.'
  },
] as const;

metaRouter.get('/modules', requireAdmin, async (req, res) => {
  try {
    // Owners have implicit access to every module.
    if (req.admin!.role === 'owner') {
      return res.json({
        modules: ADMIN_MODULES.map((module) => ({
          ...module,
          permissions: [...PERMISSION_LEVELS],
        })),
        // Owners can grant every granular permission, so return the full catalogue.
        granular_permissions: GRANULAR_PERMISSIONS,
      });
    }

    // Staff can only grant permissions they themselves possess.
    const { data, error } = await supabaseAdmin
      .from('admin_user_permissions')
      .select('module_key, level')
      .eq('admin_user_id', req.admin!.id);

    if (error) throw error;

    const permissions = new Map(
      (data ?? []).map((permission) => [
        permission.module_key,
        permission.level,
      ]),
    ); 

    const modules = ADMIN_MODULES
      .filter((module) => permissions.has(module.key))
      .map((module) => ({
        ...module,
        permissions:
          permissions.get(module.key) === 'manage'
            ? ['view', 'manage']
            : ['view'],
      }));
    const { data: granular, error: granularError } = await supabaseAdmin.from('admin_user_granular_permissions').select('permission_key').eq('admin_user_id', req.admin!.id);
    if (granularError) throw granularError;
    return res.json({ 
      modules, 
      granular_permissions: GRANULAR_PERMISSIONS.filter(p => (granular ?? []).some(g => g.permission_key === p.key)) 
    });
  } catch (error) {
    return sendError(res, error);
  }
});
