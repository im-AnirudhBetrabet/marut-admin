import { apiRequest }                                                                                 from "../../../services/api/client";
import type { BillingConfiguration, BillingProfile, BillingProfileInput, BranchBillingConfiguration } from "../types/billing.types";

function ownerPath(customerId: string, branchId?: string) {
    const base = `/customers/${encodeURIComponent(customerId)}`;
    return branchId ? `${base}/branches/${encodeURIComponent(branchId)}` : base;
}

export function listBillingProfiles(token: string, customerId: string, branchId?: string) {
    return apiRequest<{ billing_profiles: BillingProfile[] }>(`${ownerPath(customerId, branchId)}/billing-profiles`, {}, token);
}
export async function createBillingProfile(token: string, customerId: string, input: BillingProfileInput, branchId?: string) {
    const result = await apiRequest<{ billing_profile: BillingProfile }>(`${ownerPath(customerId, branchId)}/billing-profiles`, { method: "POST", body: JSON.stringify(input) }, token);
    return result.billing_profile;
}
export async function updateBillingProfile(token: string, customerId: string, profileId: string, input: Partial<BillingProfileInput>, branchId?: string) {
    const result = await apiRequest<{ billing_profile: BillingProfile }>(`${ownerPath(customerId, branchId)}/billing-profiles/${encodeURIComponent(profileId)}`, { method: "PATCH", body: JSON.stringify(input) }, token);
    return result.billing_profile;
}
export async function setBillingProfileStatus(token: string, customerId: string, profileId: string, status: "active" | "inactive", branchId?: string) {
    const result = await apiRequest<{ billing_profile: BillingProfile }>(`${ownerPath(customerId, branchId)}/billing-profiles/${encodeURIComponent(profileId)}/status`, { method: "PATCH", body: JSON.stringify({ status }) }, token);
    return result.billing_profile;
}
export function getBillingConfiguration(token: string, customerId: string, branchId?: string) {
    return apiRequest<BillingConfiguration | BranchBillingConfiguration>(`${ownerPath(customerId, branchId)}/billing-configuration`, {}, token);
}
export function saveCustomerBillingConfiguration(token: string, customerId: string, profileId: string | null, reason: string) {
    return apiRequest<BillingConfiguration>(`${ownerPath(customerId)}/billing-configuration`, { method: "PUT", body: JSON.stringify({ default_billing_profile_id: profileId, reason }) }, token);
}
export function saveBranchBillingConfiguration(token: string, customerId: string, branchId: string, mode: "inherit_parent" | "independent", profileId: string | null, reason: string) {
    return apiRequest<BranchBillingConfiguration>(`${ownerPath(customerId, branchId)}/billing-configuration`, { method: "PUT", body: JSON.stringify({ billing_mode: mode, default_billing_profile_id: profileId, reason }) }, token);
}
