import type { AdminMeResponse } from "../AuthContext";

export type ModulePermission = "view" | "manage";

/** Mirrors the backend: owners have implicit access, and manage includes view. */
export function hasModulePermission(
    admin    : AdminMeResponse | null | undefined,
    moduleKey: string,
    minimum  : ModulePermission = "view",
): boolean {
    if (!admin) {
        return false;
    }
    if (admin.role === "owner" || admin.permissions === "all") {
        return true;
    }
    if (!Array.isArray(admin.permissions)) {
        return false;
    }

    const permission = admin.permissions.find((item) => item.module_key === moduleKey);
    if (minimum === "view") {
        return permission?.level === "view" || permission?.level === "manage";
    }
    return permission?.level === "manage";
}
