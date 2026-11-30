import { useEffect, useMemo, useState, type FormEvent }                                     from "react";
import { Link, useNavigate, useParams, useLocation }                                        from "react-router-dom";
import { ArrowLeft, Building2, Pencil, RefreshCw, UserRound, X }                            from "lucide-react";
import { useAuth }                                                                          from "../../../app/useAuth";
import { hasModulePermission }                                                              from "../../../app/permissions/permissions";
import { ApiError }                                                                         from "../../../services/api/client";
import { getCustomer, getCustomerClassifications, updateCustomer, updateCustomerLifecycle } from "../api/customers.api";
import type { BusinessClassification, Customer, CustomerStatus, CustomerUpdateInput }       from "../types/customer.types";
import { CustomerBranchesPanel }                                                            from "./CustomerBranchesPanel";
import { ContactsAddressesPanel }                                                           from "./ContactsAddressesPanel";
import { BillingProfilesPanel }                                                             from "./BillingProfilesPanel";
import { CommercialSettingsPanel }                                                          from "./CommercialSettingsPanel";
import { NotesActivityPanel }                                                               from "./NotesActivityPanel";
import { CustomerRelationshipsPanel }                                                       from "./CustomerRelationshipsPanel";

function displayName(customer: Customer) {
    return customer.customer_type === "business"
        ? customer.business_name || "Unnamed business"
        : [customer.first_name, customer.middle_name, customer.last_name].filter(Boolean).join(" ") || "Unnamed customer";
}

function dateTime(value: string) {
    const date = new Date(value);
    return Number.isNaN(date.getTime()) ? "—" : new Intl.DateTimeFormat("en-IN", { dateStyle: "medium", timeStyle: "short" }).format(date);
}

function nextStatuses(status: CustomerStatus): CustomerStatus[] {
    if (status === "active") return ["inactive", "archived"];
    if (status === "inactive") return ["active", "archived"];
    return [];
}

export function CustomerDetailPage() {
    const { customerId = "" } = useParams();
    const { session, admin }  = useAuth();
    const navigate            = useNavigate();
    const location            = useLocation();
    const token               = session?.access_token;
    const canManage           = hasModulePermission(admin, "customers", "manage");

    const [customer         , setCustomer         ] = useState<Customer | null>(null);
    const [classifications  , setClassifications  ] = useState<BusinessClassification[]>([]);
    const [loading          , setLoading          ] = useState(true);
    const [error            , setError            ] = useState("");
    const [refreshKey       , setRefreshKey       ] = useState(0);
    const [editing          , setEditing          ] = useState(false);
    const [saving           , setSaving           ] = useState(false);
    const [firstName        , setFirstName        ] = useState("");
    const [middleName       , setMiddleName       ] = useState("");
    const [lastName         , setLastName         ] = useState("");
    const [businessName     , setBusinessName     ] = useState("");
    const [legalName        , setLegalName        ] = useState("");
    const [formError        , setFormError        ] = useState("");
    const [lifecycleTarget  , setLifecycleTarget  ] = useState<CustomerStatus | null>(null);
    const [lifecycleReason  , setLifecycleReason  ] = useState("");
    const [lifecycleError   , setLifecycleError   ] = useState("");
    const [updatingLifecycle, setUpdatingLifecycle] = useState(false);
    const [showCreatedBanner, setShowCreatedBanner] = useState(false);

    useEffect(() => {
    if (!token || !customerId) return;
    let active = true;
    setLoading(true);
    setCustomer(null);
    setError("");
    setEditing(false);
    setSaving(false);
    setFormError("");
    setLifecycleTarget(null);
    setLifecycleReason("");
    setLifecycleError("");
    setUpdatingLifecycle(false);
    setShowCreatedBanner(false);
    setFirstName("");
    setMiddleName("");
    setLastName("");
    setBusinessName("");
    setLegalName("");
    getCustomer(token, customerId)
      .then((record) => { if (active) { setCustomer(record); setFirstName(record.first_name ?? ""); setMiddleName(record.middle_name ?? ""); setLastName(record.last_name ?? ""); setBusinessName(record.business_name ?? ""); setLegalName(record.legal_registered_name ?? ""); } })
      .catch((cause: unknown) => { if (active) setError(cause instanceof ApiError && cause.status === 404 ? "404 Customer not found. This record may have been removed or is unavailable." : cause instanceof Error ? cause.message : "Unable to load this customer."); })
      .finally(() => { if (active) setLoading(false); });
    return () => { active = false; };
  }, [token, customerId, refreshKey]);

  useEffect(() => {
    if (location.state?.created !== true) return;
    setShowCreatedBanner(true);
    navigate(`${location.pathname}${location.search}${location.hash}`, { replace: true, state: null });
  }, [location.hash, location.pathname, location.search, location.state, navigate]);

  useEffect(() => {
    if (!token) return;
    let active = true;
    getCustomerClassifications(token, true)
      .then((response) => { if (active) setClassifications(response.classifications ?? []); })
      .catch(() => { /* Classification is supplementary to the customer record. */ });
    return () => { active = false; };
  }, [token]);

  const classificationName = useMemo(() => classifications.find((item) => item.id === customer?.business_classification_id)?.name, [classifications, customer?.business_classification_id]);

  function cancelEdit() {
    if (!customer) return;
    setFirstName(customer.first_name ?? ""); setMiddleName(customer.middle_name ?? ""); setLastName(customer.last_name ?? "");
    setBusinessName(customer.business_name ?? ""); setLegalName(customer.legal_registered_name ?? "");
    setFormError(""); setEditing(false);
  }

  async function saveProfile(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!token || !customer || saving) return;
    setFormError("");
    let input: CustomerUpdateInput;
    if (customer.customer_type === "individual") {
      if (!firstName.trim() || !lastName.trim()) { setFormError("First name and last name are required."); return; }
      const patch: { first_name?: string; middle_name?: string | null; last_name?: string } = {};
      if (firstName.trim() !== (customer.first_name ?? "")) patch.first_name = firstName.trim();
      if (middleName.trim() !== (customer.middle_name ?? "")) patch.middle_name = middleName.trim() || null;
      if (lastName.trim() !== (customer.last_name ?? "")) patch.last_name = lastName.trim();
      input = patch;
    } else {
      if (!businessName.trim()) { setFormError("Business name is required."); return; }
      const patch: { business_name?: string; legal_registered_name?: string | null } = {};
      if (businessName.trim() !== (customer.business_name ?? "")) patch.business_name = businessName.trim();
      if (legalName.trim() !== (customer.legal_registered_name ?? "")) patch.legal_registered_name = legalName.trim() || null;
      input = patch;
    }
    if (Object.keys(input).length === 0) { setEditing(false); return; }
    setSaving(true);
    try {
      const updated = await updateCustomer(token, customer.id, input);
      setCustomer(updated); setEditing(false);
    } catch (cause) {
      setFormError(cause instanceof ApiError && cause.status === 409 ? cause.message : cause instanceof Error ? cause.message : "Unable to save customer changes.");
    } finally { setSaving(false); }
  }

  async function confirmLifecycle(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!token || !customer || !lifecycleTarget || updatingLifecycle) return;
    const reason = lifecycleReason.trim();
    if (!reason) { setLifecycleError("A reason is required."); return; }
    setUpdatingLifecycle(true); setLifecycleError("");
    try {
      const updated = await updateCustomerLifecycle(token, customer.id, { status: lifecycleTarget, reason });
      setCustomer(updated); setLifecycleTarget(null); setLifecycleReason("");
    } catch (cause) {
      setLifecycleError(cause instanceof Error ? cause.message : "Unable to update customer status.");
    } finally { setUpdatingLifecycle(false); }
  }

  if (loading) return <div className="customers-workspace"><div className="customers-state" role="status"><span className="customers-loader" /><strong>Loading customer profile</strong><p>Fetching customer details…</p></div></div>;
  if (error || !customer) return <div className="customers-workspace"><Link to="/customers" className="customers-back-link"><ArrowLeft size={15} /> Back to customers</Link><div className="customers-state customers-state--error" role="alert"><strong>{error.includes("404") ? "Customer not found" : "We couldn't load this customer"}</strong><p>{error || "The requested customer record could not be found."}</p><button type="button" className="product-button product-button-secondary" onClick={() => setRefreshKey((key) => key + 1)}><RefreshCw size={15} /> Retry</button></div></div>;

  return (
    <div className="customers-workspace customers-detail-workspace">
      <Link to="/customers" className="customers-back-link"><ArrowLeft size={15} /> Back to customers</Link>
      {showCreatedBanner && <div className="customers-created-banner" role="status"><span><strong>Customer created successfully.</strong> The new customer record is ready.</span><button type="button" onClick={() => setShowCreatedBanner(false)} aria-label="Dismiss confirmation"><X size={16} /></button></div>}
      <header className="customers-detail-heading">
        <div className="customers-detail-identity"><span className={`customers-avatar customers-avatar--large customers-avatar--${customer.customer_type}`}>{customer.customer_type === "business" ? <Building2 size={22} /> : <UserRound size={22} />}</span><div><div className="customers-eyebrow">{customer.customer_type === "business" ? "BUSINESS CUSTOMER" : "INDIVIDUAL CUSTOMER"}</div><h1>{displayName(customer)}</h1><div className="customers-detail-meta"><span className="customers-code">{customer.customer_code}</span><span className={`customers-status customers-status--${customer.status}`}>{customer.status}</span></div></div></div>
        {canManage && customer.status !== "archived" && !editing && <button type="button" className="customers-secondary-button" onClick={() => setEditing(true)}><Pencil size={14} /> Edit profile</button>}
      </header>

      <section className="customers-detail-panel">
        <div className="customers-detail-panel-heading"><div><h2>Customer profile</h2><p>Core identity information and record details.</p></div></div>
        {editing ? (
          <form className="customers-detail-edit-form" onSubmit={saveProfile}>
            <div className="customers-form-grid">
              {customer.customer_type === "individual" ? <>
                <label className="customers-field"><span>First name <b>*</b></span><input value={firstName} onChange={(event) => setFirstName(event.target.value)} maxLength={120} required /></label>
                <label className="customers-field"><span>Middle name</span><input value={middleName} onChange={(event) => setMiddleName(event.target.value)} maxLength={120} /></label>
                <label className="customers-field"><span>Last name <b>*</b></span><input value={lastName} onChange={(event) => setLastName(event.target.value)} maxLength={120} required /></label>
              </> : <>
                <label className="customers-field customers-field--wide"><span>Business / trading name <b>*</b></span><input value={businessName} onChange={(event) => setBusinessName(event.target.value)} maxLength={200} required /></label>
                <label className="customers-field customers-field--wide"><span>Legal registered name</span><input value={legalName} onChange={(event) => setLegalName(event.target.value)} maxLength={200} /></label>
              </>}
            </div>
            <p className="customers-readonly-note">Customer type, customer code and business classification cannot be changed.</p>
            {formError && <p className="customers-inline-error" role="alert">{formError}</p>}
            <div className="customers-detail-edit-actions"><button type="button" className="customers-secondary-button" onClick={cancelEdit} disabled={saving}>Cancel</button><button type="submit" className="customers-primary-button" disabled={saving}>{saving ? "Saving…" : "Save changes"}</button></div>
          </form>
        ) : (
          <div className="customers-detail-fields">
            {customer.customer_type === "individual" ? <><div><span>First name</span><strong>{customer.first_name || "—"}</strong></div><div><span>Middle name</span><strong>{customer.middle_name || "—"}</strong></div><div><span>Last name</span><strong>{customer.last_name || "—"}</strong></div></> : <><div><span>Business / trading name</span><strong>{customer.business_name || "—"}</strong></div><div><span>Legal registered name</span><strong>{customer.legal_registered_name || "—"}</strong></div><div><span>Business classification</span><strong>{classificationName || (customer.business_classification_id ? "Classification unavailable" : "—")}</strong></div></>}
            <div><span>Customer type</span><strong>{customer.customer_type === "business" ? "Business" : "Individual"}</strong></div>
            <div><span>Customer code</span><strong className="customers-code">{customer.customer_code}</strong></div>
            <div><span>Created</span><strong>{dateTime(customer.created_at)}</strong></div>
            <div><span>Last updated</span><strong>{dateTime(customer.updated_at)}</strong></div>
          </div>
        )}
      </section>

      {token && <CommercialSettingsPanel customerId={customer.id} token={token} canManage={canManage} ownerStatus={customer.status} ownerName={displayName(customer)} />}
      {token && <BillingProfilesPanel customerId={customer.id} token={token} canManage={canManage} ownerStatus={customer.status} ownerName={displayName(customer)} />}
      {token && <ContactsAddressesPanel customerId={customer.id} token={token} canManage={canManage} ownerStatus={customer.status} ownerName={displayName(customer)} />}
      {token && <NotesActivityPanel customerId={customer.id} token={token} ownerStatus={customer.status} ownerName={displayName(customer)} />}
      {token && <CustomerRelationshipsPanel customer={customer} token={token} canManage={canManage} />}
      {customer.customer_type === "business" && token && <CustomerBranchesPanel customer={customer} token={token} canManage={canManage} />}

      {canManage && <section className="customers-detail-panel customers-lifecycle-panel"><div className="customers-detail-panel-heading"><div><h2>Customer status</h2><p>Manage whether this customer can be used in new activity.</p></div></div><div className="customers-lifecycle-current"><span className={`customers-status customers-status--${customer.status}`}>{customer.status}</span><span>{customer.status === "archived" ? "Archived records are read-only and cannot be reactivated." : "Status changes are recorded with a reason."}</span></div>{nextStatuses(customer.status).length > 0 && <div className="customers-lifecycle-actions">{nextStatuses(customer.status).map((status) => <button type="button" key={status} className={status === "archived" ? "customers-danger-button" : "customers-secondary-button"} onClick={() => { setLifecycleTarget(status); setLifecycleReason(""); setLifecycleError(""); }}>{status === "active" ? "Reactivate customer" : status === "inactive" ? "Deactivate customer" : "Archive customer"}</button>)}</div>}</section>}

      {lifecycleTarget && <div className="customers-modal-backdrop" role="presentation" onMouseDown={(event) => { if (event.target === event.currentTarget) setLifecycleTarget(null); }}><section className="customers-modal" role="dialog" aria-modal="true" aria-labelledby="customers-lifecycle-title"><div className="customers-modal-heading"><div><h2 id="customers-lifecycle-title">{lifecycleTarget === "archived" ? "Archive customer?" : lifecycleTarget === "inactive" ? "Deactivate customer?" : "Reactivate customer?"}</h2><p>{lifecycleTarget === "archived" ? "This is permanent. Archived customer records cannot be reactivated." : `The customer status will change to ${lifecycleTarget}.`}</p></div><button type="button" aria-label="Close" onClick={() => setLifecycleTarget(null)}><X size={18} /></button></div><form onSubmit={confirmLifecycle}><label className="customers-field"><span>Reason <b>*</b></span><textarea value={lifecycleReason} onChange={(event) => setLifecycleReason(event.target.value)} rows={4} maxLength={1000} placeholder="Enter why this status change is required…" required /></label>{lifecycleError && <p className="customers-inline-error" role="alert">{lifecycleError}</p>}<div className="customers-modal-actions"><button type="button" className="customers-secondary-button" onClick={() => setLifecycleTarget(null)} disabled={updatingLifecycle}>Cancel</button><button type="submit" className={lifecycleTarget === "archived" ? "customers-danger-button" : "customers-primary-button"} disabled={updatingLifecycle}>{updatingLifecycle ? "Updating…" : `Confirm ${lifecycleTarget}`}</button></div></form></section></div>}
      <div className="customers-detail-footnote">Created {dateTime(customer.created_at)}{customer.updated_at !== customer.created_at ? ` · Updated ${dateTime(customer.updated_at)}` : ""}</div>
    </div>
  );
}
