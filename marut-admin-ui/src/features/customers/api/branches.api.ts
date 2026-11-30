import { apiRequest } from "../../../services/api/client";
import type { BranchLifecycleInput, BranchLifecycleResponse, BranchListParams, BranchListResponse, BranchResponse, CustomerBranch } from "../types/branch.types";

function branchPath(customerId: string, branchId?: string) {
    const base = `/customers/${encodeURIComponent(customerId)}/branches`;
    return branchId ? `${base}/${encodeURIComponent(branchId)}` : base;
}

export function getBranches(accessToken: string, customerId: string, params: BranchListParams) {
    const query = new URLSearchParams();
    if (params.search) query.set("search", params.search);
    if (params.status) query.set("status", params.status);
    query.set("page", String(params.page));
    query.set("page_size", String(params.page_size));
    return apiRequest<BranchListResponse>(`${branchPath(customerId)}?${query.toString()}`, {}, accessToken);
}

export async function getBranch(accessToken: string, customerId: string, branchId: string): Promise<CustomerBranch> {
    const response = await apiRequest<BranchResponse>(branchPath(customerId, branchId), {}, accessToken);
    return response.branch;
}

export async function createBranch(accessToken: string, customerId: string, branchName: string): Promise<CustomerBranch> {
    const response = await apiRequest<BranchResponse>(branchPath(customerId), { method: "POST", body: JSON.stringify({ branch_name: branchName }) }, accessToken);
    return response.branch;
}

export async function updateBranch(accessToken: string, customerId: string, branchId: string, branchName: string): Promise<CustomerBranch> {
    const response = await apiRequest<BranchResponse>(branchPath(customerId, branchId), { method: "PATCH", body: JSON.stringify({ branch_name: branchName }) }, accessToken);
    return response.branch;
}

export async function updateBranchLifecycle(accessToken: string, customerId: string, branchId: string, input: BranchLifecycleInput): Promise<BranchLifecycleResponse> {
    return apiRequest<BranchLifecycleResponse>(`${branchPath(customerId, branchId)}/lifecycle`, { method: "PATCH", body: JSON.stringify(input) }, accessToken);
}
