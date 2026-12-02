import { describe, expect, it } from "vitest";
import { hasModulePermission } from "./permissions";
import { hasGranularPermission } from "./granular-permissions";
import type { AdminMeResponse } from "../AuthContext";

function profile(overrides: Partial<AdminMeResponse> = {}): AdminMeResponse {
  return {
    user: { id: "admin-1", auth_user_id: "auth-1", email: "admin@marut.co.in", display_name: "Admin", role: "staff", is_active: true },
    role: "staff",
    permissions: [],
    ...overrides,
  };
}

describe("hasModulePermission", () => {
  it("grants owners implicit access", () => {
    expect(hasModulePermission(profile({ role: "owner" }), "customers", "manage")).toBe(true);
  });

  it("treats the all-permissions response as full access", () => {
    expect(hasModulePermission(profile({ permissions: "all" }), "customers", "manage")).toBe(true);
  });

  it("allows manage to satisfy view and manage", () => {
    const admin = profile({ permissions: [{ module_key: "customers", level: "manage" }] });
    expect(hasModulePermission(admin, "customers", "view")).toBe(true);
    expect(hasModulePermission(admin, "customers", "manage")).toBe(true);
  });

  it("does not allow view to satisfy manage", () => {
    const admin = profile({ permissions: [{ module_key: "customers", level: "view" }] });
    expect(hasModulePermission(admin, "customers", "view")).toBe(true);
    expect(hasModulePermission(admin, "customers", "manage")).toBe(false);
  });

  it("denies missing permissions", () => {
    expect(hasModulePermission(profile(), "customers", "view")).toBe(false);
  });
});


describe("hasGranularPermission", () => {
  it("grants owners implicit granular access", () => {
    expect(hasGranularPermission(profile({ role: "owner" }), "customers.credit_limits.manage")).toBe(true);
  });

  it("grants a staff member only explicitly assigned granular permissions", () => {
    const admin = profile({ granular_permissions: ["customers.credit_limits.manage"] });
    expect(hasGranularPermission(admin, "customers.credit_limits.manage")).toBe(true);
    expect(hasGranularPermission(admin, "customers.classifications.manage")).toBe(false);
  });

  it("recognizes the lead-conversion approval permission", () => {
    const admin = profile({ granular_permissions: ["customers.approve_lead_conversion"] });
    expect(hasGranularPermission(admin, "customers.approve_lead_conversion")).toBe(true);
  });

  it("denies granular access when the administrator profile is unavailable", () => {
    expect(hasGranularPermission(null, "customers.credit_limits.manage")).toBe(false);
  });
});
