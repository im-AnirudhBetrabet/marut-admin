import { useCallback, useEffect, useState, type FormEvent } from "react";
import { MapPin, Pencil, Plus, RefreshCw, RotateCcw, Trash2, UserRound, X } from "lucide-react";
import { ApiError } from "../../../services/api/client";
import { createContactAddressRecord, deleteContactAddressRecord, listContactAddressRecords, restoreContactAddressRecord, updateContactAddressRecord } from "../api/contact-address.api";
import type { AddressInput, AddressLabel, ContactInput, ContactPurpose, CustomerAddress, CustomerContact } from "../types/contact-address.types";

type Props = { customerId: string; token: string; canManage: boolean; ownerStatus: "active" | "inactive" | "archived"; branchId?: string; ownerName?: string };
type Mode = "create" | "edit";
type ContactDraft = { name: string; designation: string; phone: string; whatsapp: string; email: string; purpose: ContactPurpose; is_primary: boolean };
type AddressDraft = { address_label: AddressLabel; address_line_1: string; address_line_2: string; area_locality: string; city: string; state: string; pin_code: string; country: string; landmark: string; instructions: string; is_default_billing: boolean; is_default_delivery: boolean };
const emptyContact: ContactDraft = { name: "", designation: "", phone: "", whatsapp: "", email: "", purpose: "general", is_primary: false };
const emptyAddress: AddressDraft = { address_label: "delivery", address_line_1: "", address_line_2: "", area_locality: "", city: "", state: "", pin_code: "", country: "India", landmark: "", instructions: "", is_default_billing: false, is_default_delivery: false };
const labels: { value: AddressLabel; label: string }[] = [{ value: "head_office", label: "Head office" }, { value: "billing", label: "Billing" }, { value: "delivery", label: "Delivery" }, { value: "warehouse", label: "Warehouse" }, { value: "other", label: "Other" }];
const purposes: { value: ContactPurpose; label: string }[] = [{ value: "general", label: "General" }, { value: "orders", label: "Orders" }, { value: "accounts", label: "Accounts" }, { value: "other", label: "Other" }];
const isDeleted = (record: { is_deleted?: boolean; deleted_at?: string | null }) => record.is_deleted === true || Boolean(record.deleted_at);

export function ContactsAddressesPanel({ customerId, token, canManage, ownerStatus, branchId, ownerName }: Props) {
  const [tab, setTab] = useState<"contacts" | "addresses">("contacts");
  const [contacts, setContacts] = useState<CustomerContact[]>([]);
  const [addresses, setAddresses] = useState<CustomerAddress[]>([]);
  const [includeDeleted, setIncludeDeleted] = useState(false);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState("");
  const [refresh, setRefresh] = useState(0);
  const [mode, setMode] = useState<Mode | null>(null);
  const [editingId, setEditingId] = useState<string | null>(null);
  const [contactDraft, setContactDraft] = useState<ContactDraft>(emptyContact);
  const [addressDraft, setAddressDraft] = useState<AddressDraft>(emptyAddress);
  const [saving, setSaving] = useState(false);
  const [formError, setFormError] = useState("");
  const [actionId, setActionId] = useState<string | null>(null);
  const readOnly = ownerStatus === "archived";

  const load = useCallback(() => {
    let active = true;
    setLoading(true); setError("");
    const request = tab === "contacts"
      ? listContactAddressRecords(token, customerId, "contacts", branchId, includeDeleted).then((r) => { if (active) setContacts((r as { contacts: CustomerContact[] }).contacts ?? []); })
      : listContactAddressRecords(token, customerId, "addresses", branchId, includeDeleted).then((r) => { if (active) setAddresses((r as { addresses: CustomerAddress[] }).addresses ?? []); });
    request.catch((cause: unknown) => { if (active) setError(cause instanceof Error ? cause.message : "Unable to load records."); }).finally(() => { if (active) setLoading(false); });
    return () => { active = false; };
  }, [token, customerId, branchId, tab, includeDeleted]);
  useEffect(() => load(), [load, refresh]);

  function startCreate() { setEditingId(null); setContactDraft(emptyContact); setAddressDraft(emptyAddress); setFormError(""); setMode("create"); }
  function startContactEdit(record: CustomerContact) { setEditingId(record.id); setContactDraft({ name: record.name ?? "", designation: record.designation ?? "", phone: record.phone ?? "", whatsapp: branchId ? "" : record.whatsapp ?? "", email: record.email ?? "", purpose: record.purpose ?? "general", is_primary: record.is_primary ?? false }); setFormError(""); setMode("edit"); }
  function startAddressEdit(record: CustomerAddress) { setEditingId(record.id); setAddressDraft({ address_label: record.address_label, address_line_1: record.address_line_1, address_line_2: record.address_line_2 ?? "", area_locality: record.area_locality ?? "", city: record.city, state: record.state, pin_code: record.pin_code, country: record.country, landmark: record.landmark ?? "", instructions: record.instructions ?? "", is_default_billing: record.is_default_billing ?? false, is_default_delivery: record.is_default_delivery ?? false }); setFormError(""); setMode("edit"); }

  async function save(event: FormEvent<HTMLFormElement>) {
    event.preventDefault(); if (saving) return; setSaving(true); setFormError("");
    try {
      if (tab === "contacts") {
        const payload: ContactInput = { name: contactDraft.name.trim(), designation: contactDraft.designation.trim() || null, phone: contactDraft.phone.trim() || null, ...(branchId ? {} : { whatsapp: contactDraft.whatsapp.trim() || null }), email: contactDraft.email.trim() || null, purpose: contactDraft.purpose, is_primary: contactDraft.is_primary };
        if (mode === "create") await createContactAddressRecord(token, customerId, "contacts", payload, branchId);
        else if (editingId) {
          const old = contacts.find((r) => r.id === editingId); const patch: Partial<ContactInput> = {};
          if (old && payload.name !== old.name) patch.name = payload.name;
          if (old && payload.designation !== (old.designation ?? null)) patch.designation = payload.designation;
          if (old && payload.phone !== (old.phone ?? null)) patch.phone = payload.phone;
          if (!branchId && old && payload.whatsapp !== (old.whatsapp ?? null)) patch.whatsapp = payload.whatsapp;
          if (old && payload.email !== (old.email ?? null)) patch.email = payload.email;
          if (old && payload.purpose !== (old.purpose ?? "general")) patch.purpose = payload.purpose;
          if (old && payload.is_primary !== (old.is_primary ?? false)) patch.is_primary = payload.is_primary;
          if (Object.keys(patch).length) await updateContactAddressRecord(token, customerId, "contacts", editingId, patch, branchId);
        }
      } else {
        const payload: AddressInput = { ...addressDraft, address_line_1: addressDraft.address_line_1.trim(), address_line_2: addressDraft.address_line_2.trim() || null, area_locality: addressDraft.area_locality.trim() || null, city: addressDraft.city.trim(), state: addressDraft.state.trim(), pin_code: addressDraft.pin_code.trim(), country: addressDraft.country.trim(), landmark: addressDraft.landmark.trim() || null, instructions: addressDraft.instructions.trim() || null };
        if (mode === "create") await createContactAddressRecord(token, customerId, "addresses", payload, branchId);
        else if (editingId) {
          const old = addresses.find((r) => r.id === editingId); const patch: Partial<AddressInput> = {};
          if (old) (Object.keys(payload) as (keyof AddressInput)[]).forEach((key) => { const previous = old[key] ?? (typeof payload[key] === "boolean" ? false : null); if (payload[key] !== previous) Object.assign(patch, { [key]: payload[key] }); });
          if (Object.keys(patch).length) await updateContactAddressRecord(token, customerId, "addresses", editingId, patch, branchId);
        }
      }
      setMode(null); setRefresh((v) => v + 1);
    } catch (cause) {
      const code = cause instanceof ApiError && typeof cause.details === "object" && cause.details !== null && "error" in cause.details ? (cause.details as { error?: { code?: string } }).error?.code : undefined;
      setFormError(code === "PRIMARY_OR_DEFAULT_CONFLICT" ? "Another active record already has this primary/default designation. Clear that designation on the existing record first, then try again." : cause instanceof Error ? cause.message : "Unable to save this record.");
    } finally { setSaving(false); }
  }

  async function removeRecord(id: string) {
    if (!window.confirm("Soft-delete this record? It will be hidden from the active list and can be restored later.")) return;
    setActionId(id); setError("");
    try { await deleteContactAddressRecord(token, customerId, tab, id, branchId); setRefresh((v) => v + 1); }
    catch (cause) { setError(cause instanceof Error ? cause.message : "Unable to delete this record."); }
    finally { setActionId(null); }
  }
  async function restoreRecord(id: string) {
    setActionId(id); setError("");
    try { await restoreContactAddressRecord(token, customerId, tab, id, branchId); setRefresh((v) => v + 1); }
    catch (cause) { const code = cause instanceof ApiError && typeof cause.details === "object" && cause.details !== null && "error" in cause.details ? (cause.details as { error?: { code?: string } }).error?.code : undefined; setError(code === "PRIMARY_OR_DEFAULT_CONFLICT" ? "Restore blocked: another active record already uses this primary/default designation. Resolve the conflict first." : cause instanceof Error ? cause.message : "Unable to restore this record."); }
    finally { setActionId(null); }
  }

  const currentCount = tab === "contacts" ? contacts.length : addresses.length;
  return <section className="customers-detail-panel customers-contact-address-panel">
    <div className="customers-detail-panel-heading customers-branches-heading"><div><h2>{ownerName ? `${ownerName} contacts & addresses` : "Contacts & addresses"}</h2><p>{branchId ? "Branch-specific records. Customer-level records are kept separate." : "Manage customer contacts and registered or delivery addresses."}</p></div>{canManage && !readOnly && <button type="button" className="customers-primary-button" onClick={startCreate}><Plus size={14} /> Add {tab === "contacts" ? "contact" : "address"}</button>}</div>
    <div className="customers-ca-toolbar"><div className="customers-ca-tabs" role="tablist" aria-label="Contact and address records"><button type="button" role="tab" aria-selected={tab === "contacts"} className={tab === "contacts" ? "is-active" : ""} onClick={() => { setTab("contacts"); setIncludeDeleted(false); }}>Contacts</button><button type="button" role="tab" aria-selected={tab === "addresses"} className={tab === "addresses" ? "is-active" : ""} onClick={() => { setTab("addresses"); setIncludeDeleted(false); }}>Addresses</button></div><label className="customers-ca-deleted"><input type="checkbox" checked={includeDeleted} onChange={(e) => setIncludeDeleted(e.target.checked)} /> Show deleted</label></div>
    {readOnly && <p className="customers-readonly-note">Archived records are read-only. Existing contact and address details remain available for reference.</p>}
    {error && <div className="customers-branches-error" role="alert">{error}<button type="button" onClick={() => setRefresh((v) => v + 1)}><RefreshCw size={13} /> Retry</button></div>}
    {loading ? <div className="customers-branches-empty" role="status"><span className="customers-loader" /> Loading {tab}…</div> : !error && currentCount === 0 ? <div className="customers-branches-empty">{tab === "contacts" ? <UserRound size={22} /> : <MapPin size={22} />}<strong>No {includeDeleted ? "records" : `active ${tab}`} found</strong><span>{includeDeleted ? "There are no records in this view." : `Add the first ${tab === "contacts" ? "contact" : "address"} for this ${branchId ? "branch" : "customer"}.`}</span></div> : !error && <div className="customers-ca-list">
      {tab === "contacts" ? contacts.map((record) => <article className={`customers-ca-record ${isDeleted(record) ? "is-deleted" : ""}`} key={record.id}><div className="customers-ca-record-icon"><UserRound size={17} /></div><div className="customers-ca-record-main"><strong>{record.name}{record.is_primary && <span className="customers-ca-tag">Primary</span>}{isDeleted(record) && <span className="customers-ca-tag is-muted">Deleted</span>}</strong><span>{record.designation || "Contact"} · {record.purpose || "general"}</span><small>{[record.phone && `Phone: ${record.phone}`, !branchId && record.whatsapp && `WhatsApp: ${record.whatsapp}`, record.email].filter(Boolean).join(" · ") || "No phone, WhatsApp or email provided"}</small></div><div className="customers-ca-actions">{canManage && !readOnly && (isDeleted(record) ? <button type="button" title="Restore contact" aria-label={`Restore ${record.name}`} disabled={actionId === record.id} onClick={() => void restoreRecord(record.id)}><RotateCcw size={15} /></button> : <><button type="button" title="Edit contact" aria-label={`Edit ${record.name}`} onClick={() => startContactEdit(record)}><Pencil size={14} /></button><button type="button" title="Delete contact" aria-label={`Delete ${record.name}`} disabled={actionId === record.id} onClick={() => void removeRecord(record.id)}><Trash2 size={14} /></button></>)}</div></article>) : addresses.map((record) => <article className={`customers-ca-record ${isDeleted(record) ? "is-deleted" : ""}`} key={record.id}><div className="customers-ca-record-icon"><MapPin size={17} /></div><div className="customers-ca-record-main"><strong>{labels.find((l) => l.value === record.address_label)?.label ?? record.address_label}{record.is_default_billing && <span className="customers-ca-tag">Billing default</span>}{record.is_default_delivery && <span className="customers-ca-tag">Delivery default</span>}{isDeleted(record) && <span className="customers-ca-tag is-muted">Deleted</span>}</strong><span>{[record.address_line_1, record.address_line_2, record.area_locality].filter(Boolean).join(", ")}</span><small>{[record.city, record.state, record.pin_code, record.country].filter(Boolean).join(", ")}</small></div><div className="customers-ca-actions">{canManage && !readOnly && (isDeleted(record) ? <button type="button" title="Restore address" aria-label="Restore address" disabled={actionId === record.id} onClick={() => void restoreRecord(record.id)}><RotateCcw size={15} /></button> : <><button type="button" title="Edit address" aria-label="Edit address" onClick={() => startAddressEdit(record)}><Pencil size={14} /></button><button type="button" title="Delete address" aria-label="Delete address" disabled={actionId === record.id} onClick={() => void removeRecord(record.id)}><Trash2 size={14} /></button></>)}</div></article>)}
    </div>}
    {mode && <div className="customers-modal-backdrop" role="presentation" onMouseDown={(e) => { if (e.target === e.currentTarget && !saving) setMode(null); }}><section className="customers-modal customers-ca-modal" role="dialog" aria-modal="true" aria-labelledby="customers-ca-form-title"><div className="customers-modal-heading"><div><h2 id="customers-ca-form-title">{mode === "create" ? "Add" : "Edit"} {tab === "contacts" ? "contact" : "address"}</h2><p>{mode === "create" ? `Add a ${tab === "contacts" ? "contact" : "location"} to this ${branchId ? "branch" : "customer"}.` : "Update this record. Historical order and invoice snapshots are not affected."}</p></div><button type="button" aria-label="Close" onClick={() => setMode(null)} disabled={saving}><X size={18} /></button></div>
      <form onSubmit={save}>
        {tab === "contacts" ? <div className="customers-form-grid"><label className="customers-field customers-field--wide"><span>Name <b>*</b></span><input required maxLength={160} value={contactDraft.name} onChange={(e) => setContactDraft({ ...contactDraft, name: e.target.value })} /></label><label className="customers-field"><span>Designation</span><input maxLength={120} value={contactDraft.designation} onChange={(e) => setContactDraft({ ...contactDraft, designation: e.target.value })} /></label><label className="customers-field"><span>Purpose</span><select value={contactDraft.purpose} onChange={(e) => setContactDraft({ ...contactDraft, purpose: e.target.value as ContactPurpose })}>{purposes.map((p) => <option key={p.value} value={p.value}>{p.label}</option>)}</select></label><label className="customers-field"><span>Phone</span><input type="tel" maxLength={50} value={contactDraft.phone} onChange={(e) => setContactDraft({ ...contactDraft, phone: e.target.value })} /></label>{!branchId && <label className="customers-field"><span>WhatsApp number</span><input type="tel" maxLength={50} value={contactDraft.whatsapp} onChange={(e) => setContactDraft({ ...contactDraft, whatsapp: e.target.value })} placeholder="Optional WhatsApp number" autoComplete="tel" /></label>}<label className="customers-field"><span>Email</span><input type="email" maxLength={254} value={contactDraft.email} onChange={(e) => setContactDraft({ ...contactDraft, email: e.target.value })} /></label><label className="customers-ca-check"><input type="checkbox" checked={contactDraft.is_primary} onChange={(e) => setContactDraft({ ...contactDraft, is_primary: e.target.checked })} /> Mark as primary contact</label></div> : <div className="customers-form-grid"><label className="customers-field"><span>Address label <b>*</b></span><select value={addressDraft.address_label} onChange={(e) => setAddressDraft({ ...addressDraft, address_label: e.target.value as AddressLabel })}>{labels.map((l) => <option key={l.value} value={l.value}>{l.label}</option>)}</select></label><label className="customers-field customers-field--wide"><span>Address line 1 <b>*</b></span><input required maxLength={250} value={addressDraft.address_line_1} onChange={(e) => setAddressDraft({ ...addressDraft, address_line_1: e.target.value })} /></label><label className="customers-field customers-field--wide"><span>Address line 2</span><input maxLength={250} value={addressDraft.address_line_2} onChange={(e) => setAddressDraft({ ...addressDraft, address_line_2: e.target.value })} /></label><label className="customers-field"><span>Area / locality</span><input maxLength={160} value={addressDraft.area_locality} onChange={(e) => setAddressDraft({ ...addressDraft, area_locality: e.target.value })} /></label><label className="customers-field"><span>City <b>*</b></span><input required maxLength={120} value={addressDraft.city} onChange={(e) => setAddressDraft({ ...addressDraft, city: e.target.value })} /></label><label className="customers-field"><span>State <b>*</b></span><input required maxLength={120} value={addressDraft.state} onChange={(e) => setAddressDraft({ ...addressDraft, state: e.target.value })} /></label><label className="customers-field"><span>PIN code <b>*</b></span><input required maxLength={20} value={addressDraft.pin_code} onChange={(e) => setAddressDraft({ ...addressDraft, pin_code: e.target.value })} /></label><label className="customers-field"><span>Country <b>*</b></span><input required maxLength={100} value={addressDraft.country} onChange={(e) => setAddressDraft({ ...addressDraft, country: e.target.value })} /></label><label className="customers-field"><span>Landmark</span><input maxLength={160} value={addressDraft.landmark} onChange={(e) => setAddressDraft({ ...addressDraft, landmark: e.target.value })} /></label><label className="customers-field customers-field--wide"><span>Delivery instructions</span><textarea rows={2} maxLength={1000} value={addressDraft.instructions} onChange={(e) => setAddressDraft({ ...addressDraft, instructions: e.target.value })} /></label><label className="customers-ca-check"><input type="checkbox" checked={addressDraft.is_default_billing} onChange={(e) => setAddressDraft({ ...addressDraft, is_default_billing: e.target.checked })} /> Default billing address</label><label className="customers-ca-check"><input type="checkbox" checked={addressDraft.is_default_delivery} onChange={(e) => setAddressDraft({ ...addressDraft, is_default_delivery: e.target.checked })} /> Default delivery address</label></div>}
        {formError && <p className="customers-inline-error" role="alert">{formError}</p>}<div className="customers-modal-actions"><button type="button" className="customers-secondary-button" onClick={() => setMode(null)} disabled={saving}>Cancel</button><button type="submit" className="customers-primary-button" disabled={saving}>{saving ? "Saving…" : mode === "create" ? "Create record" : "Save changes"}</button></div>
      </form></section></div>}
  </section>;
}
