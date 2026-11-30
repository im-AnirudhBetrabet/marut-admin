import { useCallback, useEffect, useMemo, useState } from "react";
import { Link2, Plus, RefreshCw, Trash2, X } from "lucide-react";
import { Link } from "react-router-dom";
import type { FormEvent } from "react";
import { useAuth } from "../../../app/useAuth";
import { hasGranularPermission } from "../../../app/permissions/granular-permissions";
import { getCustomers } from "../api/customers.api";
import { createCustomerRelationship, deleteCustomerRelationship, getCustomerRelationships, getRelationshipTypes } from "../api/relationships.api";
import type { Customer } from "../types/customer.types";
import type { CustomerRelationship, RelationshipType } from "../types/relationship.types";

type Props = { customer: Customer; token: string; canManage: boolean };

function customerName(customer: Customer) {
  return customer.customer_type === "business" ? customer.business_name || "Unnamed business" : [customer.first_name, customer.middle_name, customer.last_name].filter(Boolean).join(" ") || "Unnamed customer";
}
function dateLabel(value: string) {
  const date = new Date(value);
  return Number.isNaN(date.getTime()) ? "—" : new Intl.DateTimeFormat("en-IN", { dateStyle: "medium" }).format(date);
}

export function CustomerRelationshipsPanel({ customer, token, canManage }: Props) {
  const { admin } = useAuth();
  const canManageRelationships = canManage && hasGranularPermission(admin, "customers.relationships.manage") && customer.status !== "archived";
  const [types, setTypes] = useState<RelationshipType[]>([]);
  const [relationships, setRelationships] = useState<CustomerRelationship[]>([]);
  const [includeDeleted, setIncludeDeleted] = useState(false);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState("");
  const [refresh, setRefresh] = useState(0);
  const [showForm, setShowForm] = useState(false);
  const [relatedSearch, setRelatedSearch] = useState("");
  const [matches, setMatches] = useState<Customer[]>([]);
  const [selectedRelated, setSelectedRelated] = useState<Customer | null>(null);
  const [typeId, setTypeId] = useState("");
  const [role, setRole] = useState<"parent" | "subsidiary">("parent");
  const [saving, setSaving] = useState(false);
  const [formError, setFormError] = useState("");
  const [removingId, setRemovingId] = useState<string | null>(null);

  const load = useCallback(async () => {
    setLoading(true); setError("");
    try {
      const [typeResponse, relationshipResponse] = await Promise.all([
        getRelationshipTypes(token), getCustomerRelationships(token, customer.id, includeDeleted),
      ]);
      setTypes(typeResponse.relationship_types ?? []);
      setRelationships(relationshipResponse.relationships ?? []);
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : "Unable to load customer relationships.");
    } finally { setLoading(false); }
  }, [token, customer.id, includeDeleted]);
  useEffect(() => { void load(); }, [load, refresh]);

  const activeTypes = useMemo(() => types.filter((item) => item.is_active), [types]);
  const selectedType = activeTypes.find((item) => item.id === typeId);

  useEffect(() => {
    if (!showForm || !relatedSearch.trim()) { setMatches([]); return; }
    let active = true;
    const timer = window.setTimeout(() => {
      void getCustomers(token, { search: relatedSearch.trim(), page: 1, page_size: 8 })
        .then((result) => { if (active) setMatches((result.customers ?? []).filter((item) => item.id !== customer.id && item.status !== "archived")); })
        .catch(() => { if (active) setMatches([]); });
    }, 250);
    return () => { active = false; window.clearTimeout(timer); };
  }, [token, customer.id, relatedSearch, showForm]);

  function openForm() {
    setSelectedRelated(null); setRelatedSearch(""); setTypeId(""); setRole("parent"); setFormError(""); setShowForm(true);
  }

  async function saveRelationship(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!selectedRelated || !typeId || saving) return;
    setSaving(true); setFormError("");
    try {
      await createCustomerRelationship(token, customer.id, {
        related_customer_id: selectedRelated.id,
        relationship_type_id: typeId,
        ...(selectedType?.is_directional ? { current_customer_role: role } : {}),
      });
      setShowForm(false); setRefresh((value) => value + 1);
    } catch (cause) {
      setFormError(cause instanceof Error ? cause.message : "Unable to create relationship.");
    } finally { setSaving(false); }
  }

  async function removeRelationship(item: CustomerRelationship) {
    if (!window.confirm(`Remove the relationship with ${item.related_customer?.display_name ?? "this customer"}?`)) return;
    setRemovingId(item.id); setError("");
    try { await deleteCustomerRelationship(token, customer.id, item.id); setRefresh((value) => value + 1); }
    catch (cause) { setError(cause instanceof Error ? cause.message : "Unable to remove relationship."); }
    finally { setRemovingId(null); }
  }

  return <section className="customers-detail-panel customers-relationships-panel">
    <div className="customers-detail-panel-heading"><div><h2>Customer relationships</h2><p>Connect this customer to other customer records without sharing their operational data.</p></div>{canManageRelationships && <button type="button" className="customers-primary-button" onClick={openForm}><Plus size={14} /> Add relationship</button>}</div>
    <div className="customers-relationships-toolbar"><label><input type="checkbox" checked={includeDeleted} onChange={(event) => setIncludeDeleted(event.target.checked)} /> Show removed relationships</label><button type="button" className="customers-icon-button" aria-label="Refresh relationships" onClick={() => setRefresh((value) => value + 1)}><RefreshCw size={14} /></button></div>
    {error && <p className="customers-inline-error" role="alert">{error}</p>}
    {loading ? <div className="customers-branches-empty" role="status"><span className="customers-loader" /> Loading relationships…</div> : relationships.length === 0 ? <div className="customers-branches-empty"><Link2 size={22} /><strong>No relationships yet</strong><span>{includeDeleted ? "No relationships found, including removed links." : "Related customers will appear here once linked."}</span></div> : <div className="customers-relationships-list">{relationships.map((item) => {
      const removed = Boolean(item.deleted_at);
      const type = item.relationship_type;
      const relationLabel = type?.is_directional ? (item.current_customer_role === "parent" ? "Parent of" : "Subsidiary of") : type?.name ?? "Relationship";
      return <article className={`customers-relationship-row${removed ? " is-deleted" : ""}`} key={item.id}>
        <span className="customers-relationship-icon"><Link2 size={17} /></span>
        <div className="customers-relationship-main"><strong>{item.related_customer ? <Link className="customers-relationship-customer-link" to={`/customers/${encodeURIComponent(item.related_customer.id)}`}>{item.related_customer.display_name}</Link> : "Customer unavailable"}</strong><small>{item.related_customer?.customer_code ?? ""}{item.related_customer ? ` · ${item.related_customer.status}` : ""}</small></div>
        <span className="customers-relationship-type">{relationLabel}{type?.is_directional && type.name ? ` · ${type.name}` : ""}</span>
        <span className={`customers-relationship-status${removed ? " is-deleted" : ""}`}>{removed ? `Removed ${dateLabel(item.deleted_at!)}` : "Active"}</span>
        {!removed && canManageRelationships && <button type="button" className="customers-icon-button customers-relationship-remove" aria-label="Remove relationship" title="Remove relationship" disabled={removingId === item.id} onClick={() => void removeRelationship(item)}><Trash2 size={14} /></button>}
      </article>;
    })}</div>}
    {customer.status === "archived" && <p className="customers-readonly-note">Archived customers are read-only; relationships cannot be changed.</p>}
    {showForm && <div className="customers-modal-backdrop" role="presentation" onMouseDown={(event) => { if (!saving && event.target === event.currentTarget) setShowForm(false); }}><section className="customers-modal customers-relationship-modal" onMouseDown={(event) => event.stopPropagation()} role="dialog" aria-modal="true" aria-labelledby="relationship-form-title"><div className="customers-modal-heading"><div><h2 id="relationship-form-title">Add customer relationship</h2><p>Choose another customer and define how the records are connected.</p></div><button type="button" aria-label="Close" disabled={saving} onClick={() => setShowForm(false)}><X size={18} /></button></div><form onSubmit={saveRelationship}>
      <label className="customers-field"><span>Relationship type <b>*</b></span><select value={typeId} onChange={(event) => setTypeId(event.target.value)} required><option value="">Select relationship type</option>{activeTypes.map((item) => <option key={item.id} value={item.id}>{item.name}</option>)}</select></label>
      <label className="customers-field"><span>Related customer <b>*</b></span>{selectedRelated ? <div className="customers-relationship-selected"><span>{customerName(selectedRelated)} ({selectedRelated.customer_code})</span><button type="button" onClick={() => { setSelectedRelated(null); setRelatedSearch(""); }} aria-label="Change customer"><X size={14} /></button></div> : <><input value={relatedSearch} onChange={(event) => setRelatedSearch(event.target.value)} placeholder="Search by customer name or code…" autoFocus /><div className="customers-relationship-matches">{matches.map((item) => <button type="button" key={item.id} onClick={() => { setSelectedRelated(item); setMatches([]); }}><strong>{customerName(item)}</strong><small>{item.customer_code} · {item.customer_type}</small></button>)}</div></>}</label>
      {selectedType?.is_directional && <label className="customers-field"><span>Current customer role <b>*</b></span><select value={role} onChange={(event) => setRole(event.target.value as "parent" | "subsidiary")}><option value="parent">This customer is the parent</option><option value="subsidiary">This customer is the subsidiary</option></select></label>}
      {formError && <p className="customers-inline-error" role="alert">{formError}</p>}<div className="customers-modal-actions"><button type="button" className="customers-secondary-button" disabled={saving} onClick={() => setShowForm(false)}>Cancel</button><button type="submit" className="customers-primary-button" disabled={saving || !selectedRelated || !typeId}>{saving ? "Saving…" : "Create relationship"}</button></div>
    </form></section></div>}
  </section>;
}
