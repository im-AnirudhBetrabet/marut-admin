export type BranchStatus = "active" | "inactive" | "archived";

export type CustomerBranch = {
    id: string;
    customer_id: string;
    branch_name: string;
    status: BranchStatus;
    created_at: string;
    updated_at: string;
    created_by: string | null;
    updated_by: string | null;
};

export type BranchListResponse = {
    branches: CustomerBranch[];
    pagination: { page: number; page_size: number; total: number; total_pages: number };
};

export type BranchResponse = { branch: CustomerBranch };
export type BranchLifecycleResponse = { lifecycle: Record<string, unknown>; branch: CustomerBranch };
export type BranchListParams = { search?: string; status?: BranchStatus; page: number; page_size: number };
export type BranchLifecycleInput = { status: BranchStatus; reason: string };
