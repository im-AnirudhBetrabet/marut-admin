import { useCallback, useEffect, useState, type FormEvent }                          from "react";
import { Building2, ChevronLeft, ChevronRight, Plus, RefreshCw, Pencil, X }          from "lucide-react";
import { ApiError }                                                                  from "../../../services/api/client";
import { createBranch, getBranch, getBranches, updateBranch, updateBranchLifecycle } from "../api/branches.api";
import type { BranchStatus, CustomerBranch }                                         from "../types/branch.types";
import type { Customer }                                                             from "../types/customer.types";
import { ContactsAddressesPanel }                                                    from "./ContactsAddressesPanel";
import { BillingProfilesPanel }                                                      from "./BillingProfilesPanel";
import { CommercialSettingsPanel }                                                   from "./CommercialSettingsPanel";

type Props = { customer: Customer; token: string; canManage: boolean };
const PAGE_SIZE = 10;

function formatDate(value: string) {
    const date = new Date(value);
    return Number.isNaN(date.getTime()) ? "—" : new Intl.DateTimeFormat("en-IN", { dateStyle: "medium" }).format(date);
}
function nextStatuses(status: BranchStatus): BranchStatus[] {
    if (status === "active") return ["inactive", "archived"];
    if (status === "inactive") return ["active", "archived"];
    return [];
}

export function CustomerBranchesPanel({ customer, token, canManage }: Props) {
    const [branches, setBranches] = useState<CustomerBranch[]>([]);
    const [selected, setSelected] = useState<CustomerBranch | null>(null);
    const [search, setSearch] = useState("");
    const [status, setStatus] = useState<"all" | BranchStatus>("all");
    const [page, setPage] = useState(1);
    const [total, setTotal] = useState(0);
    const [totalPages, setTotalPages] = useState(0);
    const [loading, setLoading] = useState(true);
    const [error, setError] = useState("");
    const [refresh, setRefresh] = useState(0);
    const [formMode, setFormMode] = useState<"create" | "edit" | null>(null);
    const [branchName, setBranchName] = useState("");
    const [saving, setSaving] = useState(false);
    const [formError, setFormError] = useState("");
    const [lifecycleTarget, setLifecycleTarget] = useState<BranchStatus | null>(null);
    const [reason, setReason] = useState("");
    const [lifecycleError, setLifecycleError] = useState("");

    const load = useCallback(() => {
        let active = true;
        setLoading(true);
        setError("");
        getBranches(token, customer.id, { search: search.trim() || undefined, status: status === "all" ? undefined : status, page, page_size: PAGE_SIZE })
            .then((result) => { if (active) { setBranches(result.branches ?? []); setTotal(result.pagination.total); setTotalPages(result.pagination.total_pages); } })
            .catch((cause: unknown) => { if (active) setError(cause instanceof Error ? cause.message : "Unable to load branches."); })
            .finally(() => { if (active) setLoading(false); });
        return () => { active = false; };
    }, [token, customer.id, search, status, page]);

    useEffect(() => load(), [load, refresh]);

    async function openBranch(branch: CustomerBranch) {
        try {
            const detail = await getBranch(token, customer.id, branch.id);
            setSelected(detail);
        } catch (cause) {
            setError(cause instanceof Error ? cause.message : "Unable to load branch details.");
        }
    }

    function openCreate() { setBranchName(""); setFormError(""); setFormMode("create"); }
    function openEdit() { if (!selected) return; setBranchName(selected.branch_name); setFormError(""); setFormMode("edit"); }

    async function saveBranch(event: FormEvent<HTMLFormElement>) {
        event.preventDefault();
        if (saving || !branchName.trim()) { if (!branchName.trim()) setFormError("Branch name is required."); return; }
        setSaving(true); setFormError("");
        try {
            if (formMode === "create") {
                const created = await createBranch(token, customer.id, branchName.trim());
                setFormMode(null); setPage(1); setRefresh((v) => v + 1); setSelected(created);
            } else if (formMode === "edit" && selected) {
                const updated = await updateBranch(token, customer.id, selected.id, branchName.trim());
                setSelected(updated); setFormMode(null); setRefresh((v) => v + 1);
            }
        } catch (cause) {
            setFormError(cause instanceof ApiError ? cause.message : cause instanceof Error ? cause.message : "Unable to save branch.");
        } finally { setSaving(false); }
    }

    async function confirmLifecycle(event: FormEvent<HTMLFormElement>) {
        event.preventDefault();
        if (!selected || !lifecycleTarget || !reason.trim() || saving) return;
        setSaving(true); setLifecycleError("");
        try {
            const response = await updateBranchLifecycle(token, customer.id, selected.id, { status: lifecycleTarget, reason: reason.trim() });
            setSelected(response.branch); setLifecycleTarget(null); setReason(""); setRefresh((v) => v + 1);
        } catch (cause) {
            setLifecycleError(cause instanceof Error ? cause.message : "Unable to update branch status.");
        } finally { setSaving(false); }
    }

    return <section className="customers-detail-panel customers-branches-panel">
        <div className="customers-detail-panel-heading customers-branches-heading"><div><h2>Branches</h2><p>Manage operating locations under this business customer.</p></div>{canManage && customer.status !== "archived" && <button type="button" className="customers-primary-button" onClick={openCreate}><Plus size={14} /> Add branch</button>}</div>
        <div className="customers-branches-toolbar"><label className="customers-branches-search"><span className="sr-only">Search branches</span><input value={search} onChange={(event) => { setSearch(event.target.value); setPage(1); }} placeholder="Search branch names…" /></label><label className="customers-branches-status"><span>Status</span><select value={status} onChange={(event) => { setStatus(event.target.value as "all" | BranchStatus); setPage(1); }}><option value="all">All statuses</option><option value="active">Active</option><option value="inactive">Inactive</option><option value="archived">Archived</option></select></label></div>
        {error && <div className="customers-branches-error" role="alert">{error}<button type="button" onClick={() => setRefresh((v) => v + 1)}><RefreshCw size={13} /> Retry</button></div>}
        {loading ? <div className="customers-branches-empty" role="status"><span className="customers-loader" /> Loading branches…</div> : !error && branches.length === 0 ? <div className="customers-branches-empty"><Building2 size={22} /><strong>{search || status !== "all" ? "No matching branches" : "No branches yet"}</strong><span>{search || status !== "all" ? "Try adjusting your search or status filter." : "Add the first operating location for this business customer."}</span></div> : !error && <>
            <div className="customers-branches-list">{branches.map((branch) => <button type="button" className="customers-branch-row" key={branch.id} onClick={() => void openBranch(branch)}><span className="customers-branch-icon"><Building2 size={17} /></span><span className="customers-branch-main"><strong>{branch.branch_name}</strong><small>Created {formatDate(branch.created_at)}</small></span><span className={`customers-status customers-status--${branch.status}`}>{branch.status}</span><ChevronRight size={16} className="customers-branch-chevron" /></button>)}</div>
            <div className="customers-branches-pagination"><span>{total === 0 ? "0 branches" : `${(page - 1) * PAGE_SIZE + 1}–${Math.min(page * PAGE_SIZE, total)} of ${total} branches`}</span><div><button type="button" aria-label="Previous page" disabled={page <= 1} onClick={() => setPage((v) => Math.max(1, v - 1))}><ChevronLeft size={15} /></button><span>Page {page} of {Math.max(totalPages, 1)}</span><button type="button" aria-label="Next page" disabled={page >= totalPages} onClick={() => setPage((v) => v + 1)}><ChevronRight size={15} /></button></div></div>
        </>}

        {selected && <div className="customers-modal-backdrop" role="presentation" onMouseDown={(event) => { if (event.target === event.currentTarget) setSelected(null); }}><section className="customers-modal customers-branch-detail" role="dialog" aria-modal="true" aria-labelledby="branch-detail-title"><div className="customers-modal-heading"><div><div className="customers-eyebrow">BRANCH PROFILE</div><h2 id="branch-detail-title">{selected.branch_name}</h2><p><span className={`customers-status customers-status--${selected.status}`}>{selected.status}</span></p></div><button type="button" aria-label="Close" onClick={() => setSelected(null)}><X size={18} /></button></div><div className="customers-detail-fields"><div><span>Branch name</span><strong>{selected.branch_name}</strong></div><div><span>Status</span><strong>{selected.status}</strong></div><div><span>Created</span><strong>{formatDate(selected.created_at)}</strong></div><div><span>Last updated</span><strong>{formatDate(selected.updated_at)}</strong></div></div><CommercialSettingsPanel customerId={customer.id} branchId={selected.id} token={token} canManage={canManage} ownerStatus={customer.status === "archived" || selected.status === "archived" ? "archived" : selected.status} ownerName={selected.branch_name} /> <BillingProfilesPanel customerId={customer.id} branchId={selected.id} token={token} canManage={canManage} ownerStatus={customer.status === "archived" || selected.status === "archived" ? "archived" : selected.status} ownerName={selected.branch_name} /><ContactsAddressesPanel customerId={customer.id} branchId={selected.id} token={token} canManage={canManage} ownerStatus={customer.status === "archived" || selected.status === "archived" ? "archived" : selected.status} ownerName={selected.branch_name} />{canManage && selected.status !== "archived" && customer.status !== "archived" && <div className="customers-lifecycle-actions"><button type="button" className="customers-secondary-button" onClick={openEdit}><Pencil size={13} /> Edit branch name</button>{nextStatuses(selected.status).map((next) => <button type="button" key={next} className={next === "archived" ? "customers-danger-button" : "customers-secondary-button"} onClick={() => { setLifecycleTarget(next); setReason(""); setLifecycleError(""); }}>{next === "active" ? "Reactivate" : next === "inactive" ? "Deactivate" : "Archive"}</button>)}</div>}{selected.status === "archived" && <p className="customers-readonly-note">Archived branches are read-only and cannot be reactivated.</p>}</section></div>}

        {formMode && <div className="customers-modal-backdrop" role="presentation" onMouseDown={(event) => { if (event.target === event.currentTarget && !saving) setFormMode(null); }}><section className="customers-modal" role="dialog" aria-modal="true" aria-labelledby="branch-form-title"><div className="customers-modal-heading"><div><h2 id="branch-form-title">{formMode === "create" ? "Add branch" : "Edit branch name"}</h2><p>{formMode === "create" ? "Create an operating location for this business customer." : "Update the branch display name."}</p></div><button type="button" aria-label="Close" onClick={() => setFormMode(null)} disabled={saving}><X size={18} /></button></div><form onSubmit={saveBranch}><label className="customers-field"><span>Branch name <b>*</b></span><input value={branchName} onChange={(event) => setBranchName(event.target.value)} maxLength={200} autoFocus required placeholder="e.g. Bengaluru North" /></label>{formError && <p className="customers-inline-error" role="alert">{formError}</p>}<div className="customers-modal-actions"><button type="button" className="customers-secondary-button" onClick={() => setFormMode(null)} disabled={saving}>Cancel</button><button type="submit" className="customers-primary-button" disabled={saving}>{saving ? "Saving…" : formMode === "create" ? "Create branch" : "Save changes"}</button></div></form></section></div>}

        {lifecycleTarget && selected && <div className="customers-modal-backdrop" role="presentation"><section className="customers-modal" role="dialog" aria-modal="true" aria-labelledby="branch-lifecycle-title"><div className="customers-modal-heading"><div><h2 id="branch-lifecycle-title">{lifecycleTarget === "archived" ? "Archive branch?" : lifecycleTarget === "inactive" ? "Deactivate branch?" : "Reactivate branch?"}</h2><p>{lifecycleTarget === "archived" ? "Archived branches become read-only and cannot be reactivated." : `The branch status will change to ${lifecycleTarget}.`}</p></div><button type="button" aria-label="Close" onClick={() => setLifecycleTarget(null)}><X size={18} /></button></div><form onSubmit={confirmLifecycle}><label className="customers-field"><span>Reason <b>*</b></span><textarea value={reason} onChange={(event) => setReason(event.target.value)} rows={4} maxLength={1000} placeholder="Enter why this status change is required…" required /></label>{lifecycleError && <p className="customers-inline-error" role="alert">{lifecycleError}</p>}<div className="customers-modal-actions"><button type="button" className="customers-secondary-button" onClick={() => setLifecycleTarget(null)} disabled={saving}>Cancel</button><button type="submit" className={lifecycleTarget === "archived" ? "customers-danger-button" : "customers-primary-button"} disabled={saving}>{saving ? "Updating…" : `Confirm ${lifecycleTarget}`}</button></div></form></section></div>}
    </section>;
}
