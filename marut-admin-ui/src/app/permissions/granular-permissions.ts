import type { AdminMeResponse } from "../AuthContext";

export type GranularPermissionKey      = | "customers.credit_limits.manage" | "customers.classifications.manage" | "customers.relationships.manage"; 
export type GranularPermissionMetadata = {
  key        : GranularPermissionKey;
  label      : string;
  description: string;
};

/** Mirrors the API catalogue. Owners receive implicit access and the API's
 * /meta/modules response currently omits this catalogue for owners. */
export const OWNER_GRANTABLE_GRANULAR_PERMISSIONS: GranularPermissionMetadata[] = [
  {
    key        : "customers.credit_limits.manage",
    label      : "Manage credit limits",
    description: "Configure customer and branch credit limits.",
  },
  {
    key        : "customers.classifications.manage",
    label      : "Manage classifications",
    description: "Manage customer business classifications.",
  },
  {
    key        : "customers.relationships.manage",
    label      : "Manage relationships",
    description: "Manage relationships between customers.",
  },
];

export function hasGranularPermission(admin: AdminMeResponse | null | undefined, permissionKey: GranularPermissionKey): boolean {
  if (!admin) return false;
  if (admin.role === "owner" || admin.permissions === "all") return true;
  return admin.granular_permissions?.includes(permissionKey) ?? false;
}
