import { useCallback, useEffect, useState, type FormEvent }                                                                                                                                    from "react";
import { Check, Pencil, Plus, RefreshCw }                                                                                                                                                      from "lucide-react";
import { ApiError }                                                                                                                                                                            from "../../../services/api/client";
import { createBillingProfile, getBillingConfiguration, listBillingProfiles, saveBranchBillingConfiguration, saveCustomerBillingConfiguration, setBillingProfileStatus, updateBillingProfile } from "../api/billing.api";
import type { BillingConfiguration, BillingProfile, BillingProfileInput, BranchBillingConfiguration, GstRegistrationType }                                                                     from "../types/billing.types";

type Props = { 
    customerId : string; 
    token      : string; 
    canManage  : boolean; 
    ownerStatus: "active" | "inactive" | "archived"; 
    branchId  ?: string; 
    ownerName ?: string 
};

type Draft = { 
    billing_name          : string;
    legal_registered_name : string;
    gstin                 : string;
    pan                   : string;
    gst_registration_type : GstRegistrationType | "";
    address_line_1        : string;
    address_line_2        : string;
    area_locality         : string;
    city                  : string;
    state                 : string;
    pin_code              : string;
    country               : string;
    contact_name          : string;
    contact_phone         : string;
    contact_email         : string 
};

const emptyDraft: Draft = { 
    billing_name         : "", 
    legal_registered_name: "",
    gstin                : "",
    pan                  : "",
    gst_registration_type: "",
    address_line_1       : "",
    address_line_2       : "",
    area_locality        : "",
    city                 : "",
    state                : "",
    pin_code             : "",
    country              : "India",
    contact_name         : "",
    contact_phone        : "",
    contact_email        : "" 
};

const gstTypes: GstRegistrationType[] = ["regular", "composition", "unregistered", "other"];

const asInput = (d: Draft): BillingProfileInput => (
    {
        billing_name         : d.billing_name.trim(),
        legal_registered_name: d.legal_registered_name.trim() || null,
        gstin                : d.gstin.trim().toUpperCase() || null,
        pan                  : d.pan.trim().toUpperCase() || null,
        gst_registration_type: d.gst_registration_type || null,
        address_line_1       : d.address_line_1.trim(),
        address_line_2       : d.address_line_2.trim() || null,
        area_locality        : d.area_locality.trim() || null,
        city                 : d.city.trim(),
        state                : d.state.trim(),
        pin_code             : d.pin_code.trim(),
        country              : d.country.trim(),
        contact_name         : d.contact_name.trim() || null,
        contact_phone        : d.contact_phone.trim() || null,
        contact_email        : d.contact_email.trim() || null,
    }
);

const changedFields = (previous: BillingProfile, next: BillingProfileInput): Partial<BillingProfileInput> => {
    const before = asInput(toDraft(previous));
    return Object.fromEntries(
        (Object.keys(next) as (keyof BillingProfileInput)[])
            .filter((key) => (before[key] ?? null) !== (next[key] ?? null))
            .map((key) => [key, next[key]])
    ) as Partial<BillingProfileInput>;
};
const toDraft = (p: BillingProfile): Draft => ({ billing_name: p.billing_name ?? "", legal_registered_name: p.legal_registered_name ?? "", gstin: p.gstin ?? "", pan: p.pan ?? "", gst_registration_type: p.gst_registration_type ?? "", address_line_1: p.address_line_1 ?? "", address_line_2: p.address_line_2 ?? "", area_locality: p.area_locality ?? "", city: p.city ?? "", state: p.state ?? "", pin_code: p.pin_code ?? "", country: p.country ?? "India", contact_name: p.contact_name ?? "", contact_phone: p.contact_phone ?? "", contact_email: p.contact_email ?? "" });

export function BillingProfilesPanel({ customerId, token, canManage, ownerStatus, branchId, ownerName }: Props) {
    const [profiles     , setProfiles     ] = useState<BillingProfile[]>([]);
    const [config       , setConfig       ] = useState<BillingConfiguration | BranchBillingConfiguration | null>(null);
    const [loading      , setLoading      ] = useState(true);
    const [error        , setError        ] = useState("");
    const [refresh      , setRefresh      ] = useState(0);
    const [editing      , setEditing      ] = useState<BillingProfile | null | undefined>(undefined);
    const [draft        , setDraft        ] = useState<Draft>(emptyDraft);
    const [saving       , setSaving       ] = useState(false);
    const [formError    , setFormError    ] = useState("");
    const [configMode   , setConfigMode   ] = useState<"inherit_parent" | "independent">("inherit_parent");
    const [configProfile, setConfigProfile] = useState("");
    const [reason       , setReason       ] = useState("");
    const [configOpen   , setConfigOpen   ] = useState(false);
    const readOnly = ownerStatus === "archived";

    const load = useCallback(async () => {
        setLoading(true); setError("");
        try {
            const [list, configuration] = await Promise.all([
                listBillingProfiles(token, customerId, branchId),
                getBillingConfiguration(token, customerId, branchId),
            ]);
            setProfiles(list.billing_profiles ?? []);
            setConfig(configuration);
            if (branchId) {
                const branchConfig = configuration as BranchBillingConfiguration;
                setConfigMode(branchConfig.billing_mode);
                setConfigProfile(branchConfig.default_billing_profile_id ?? "");
            } else {
                setConfigMode("inherit_parent");
                setConfigProfile(configuration.default_billing_profile_id ?? "");
            }
        } catch (cause) { setError(cause instanceof Error ? cause.message : "Unable to load billing profiles."); }
        finally { setLoading(false); }
    }, [token, customerId, branchId]);
    useEffect(() => { void load(); }, [load, refresh]);

    function startCreate() { setEditing(null); setDraft(emptyDraft); setFormError(""); }
    function startEdit(profile: BillingProfile) { setEditing(profile); setDraft(toDraft(profile)); setFormError(""); }

    async function submitProfile(event: FormEvent<HTMLFormElement>) {
        event.preventDefault();
        if (!draft.billing_name.trim() || !draft.address_line_1.trim() || !draft.city.trim() || !draft.state.trim() || !draft.pin_code.trim() || !draft.country.trim()) {
            setFormError("Complete all required fields."); return;
        }
        if ((draft.gstin.trim() || draft.pan.trim()) && !draft.gst_registration_type) {
            setFormError("GST registration type is required when GSTIN or PAN is supplied."); return;
        }
        setSaving(true); setFormError("");
        try {
            const input = asInput(draft);
            if (editing) {
                const patch = changedFields(editing, input);
                if (Object.keys(patch).length > 0) {
                    await updateBillingProfile(token, customerId, editing.id, patch, branchId);
                    setRefresh((v) => v + 1);
                }
            } else {
                await createBillingProfile(token, customerId, input, branchId);
                setRefresh((v) => v + 1);
            }
            setEditing(undefined);
        } catch (cause) { setFormError(cause instanceof ApiError ? cause.message : cause instanceof Error ? cause.message : "Unable to save profile."); }
        finally { setSaving(false); }
    }

    async function changeStatus(profile: BillingProfile) {
        const next = profile.status === "active" ? "inactive" : "active";
        if (!window.confirm(`${next === "inactive" ? "Deactivate" : "Activate"} “${profile.billing_name}”?`)) return;
        try { await setBillingProfileStatus(token, customerId, profile.id, next, branchId); setRefresh((v) => v + 1); }
        catch (cause) { setError(cause instanceof Error ? cause.message : "Unable to change profile status."); }
    }

    async function saveConfiguration(event: FormEvent<HTMLFormElement>) {
        event.preventDefault();
        if (!reason.trim()) return;
        if (branchId && configMode === "independent" && !configProfile) return;
        setSaving(true); setError("");
        try {
            if (branchId) await saveBranchBillingConfiguration(token, customerId, branchId, configMode, configMode === "independent" ? configProfile : null, reason.trim());
            else await saveCustomerBillingConfiguration(token, customerId, configProfile || null, reason.trim());
            setConfigOpen(false); setReason(""); setRefresh((v) => v + 1);
        } catch (cause) { setError(cause instanceof Error ? cause.message : "Unable to update billing configuration."); }
        finally { setSaving(false); }
    }

    const selectedProfile = config?.effective_profile;
    const activeProfiles = profiles.filter((p) => p.status === "active");
    const branchConfig = config && "billing_mode" in config ? config : null;
    return (
        <section className="customers-detail-panel customers-billing-panel">
            <div className="customers-detail-panel-heading">
                <div>
                <h2>Billing profiles</h2>
                <p>
                    {branchId
                    ? `Billing details for ${ownerName ?? "this branch"}.`
                    : "Manage billing identities and the default billing profile."}
                </p>
                </div>
                {canManage && !readOnly && (
                <button
                    type="button"
                    className="customers-primary-button"
                    onClick={startCreate}
                >
                    <Plus size={14} /> Add profile
                </button>
                )}
            </div>
            {error && (
                <div className="customers-branches-error" role="alert">
                {error}
                <button type="button" onClick={() => setRefresh((v) => v + 1)}>
                    <RefreshCw size={13} /> Retry
                </button>
                </div>
            )}
            {loading ? (
                <div className="customers-branches-empty">
                <span className="customers-loader" /> Loading billing configuration…
                </div>
            ) : (
                <>
                <div className="customers-billing-effective">
                    <div>
                    <span className="customers-eyebrow">EFFECTIVE BILLING PROFILE</span>
                    <strong>{selectedProfile?.billing_name ?? "Not configured"}</strong>
                    <small>
                        {branchId
                        ? `Source: ${config?.source ?? "none"}${
                            config?.source === "parent" ? " (inherited)" : ""
                            }`
                        : "Customer default"}
                    </small>
                    </div>
                    {canManage && !readOnly && (
                    <button
                        type="button"
                        className="customers-secondary-button"
                        onClick={() => {
                        setConfigMode(branchConfig?.billing_mode ?? "inherit_parent");
                        setConfigProfile(config?.default_billing_profile_id ?? "");
                        setReason("");
                        setConfigOpen(true);
                        }}
                    >
                        {branchId ? "Configure billing" : "Change default"}
                    </button>
                    )}
                </div>
                {branchId && (
                    <div className="customers-billing-mode">
                    <span>Branch billing mode</span>
                    <strong>
                        {branchConfig?.billing_mode === "independent"
                        ? "Independent"
                        : "Inherit from customer"}
                    </strong>
                    </div>
                )}
                <div className="customers-billing-list">
                    {profiles.length === 0 ? (
                    <div className="customers-branches-empty">
                        No billing profiles yet. Add a profile to configure billing details.
                    </div>
                    ) : (
                    profiles.map((profile) => {
                        const selected = branchId
                        ? branchConfig?.billing_mode === "independent" &&
                            config?.default_billing_profile_id === profile.id
                        : config?.default_billing_profile_id === profile.id;
                        return (
                        <article className="customers-billing-card" key={profile.id}>
                            <div className="customers-billing-card-main">
                            <strong>
                                {profile.billing_name}{" "}
                                {selected && (
                                <span className="customers-ca-tag">
                                    <Check size={11} /> Default
                                </span>
                                )}
                            </strong>
                            <span>
                                {profile.legal_registered_name ||
                                "No registered legal name"}
                            </span>
                            <small>
                                {[profile.city, profile.state, profile.pin_code]
                                .filter(Boolean)
                                .join(", ")}
                            </small>
                            <small>
                                {profile.gstin ? `GSTIN: ${profile.gstin}` : "No GSTIN"}
                                {profile.pan ? ` · PAN: ${profile.pan}` : ""}
                            </small>
                            </div>
                            <span
                            className={`customers-status customers-status--${profile.status}`}
                            >
                            {profile.status}
                            </span>
                            {canManage && !readOnly && (
                            <div className="customers-ca-actions">
                                <button
                                type="button"
                                title="Edit profile"
                                onClick={() => startEdit(profile)}
                                >
                                <Pencil size={14} />
                                </button>
                                <button
                                type="button"
                                title={
                                    profile.status === "active"
                                    ? "Deactivate profile"
                                    : "Activate profile"
                                }
                                onClick={() => void changeStatus(profile)}
                                >
                                {profile.status === "active" ? "Off" : "On"}
                                </button>
                            </div>
                            )}
                        </article>
                        );
                    })
                    )}
                </div>
                </>
            )}
            {editing !== undefined && (
                <div className="customers-modal-backdrop" role="presentation">
                <section
                    className="customers-modal customers-billing-modal"
                    role="dialog"
                    aria-modal="true"
                    aria-labelledby="billing-profile-title"
                >
                    <div className="customers-modal-heading">
                    <div>
                        <h2 id="billing-profile-title">
                        {editing ? "Edit billing profile" : "New billing profile"}
                        </h2>
                        <p>
                        Billing details are separate from delivery and physical addresses.
                        </p>
                    </div>
                    <button
                        type="button"
                        onClick={() => setEditing(undefined)}
                        aria-label="Close"
                        disabled={saving}
                    >
                        <span>×</span>
                    </button>
                    </div>
                    <form onSubmit={submitProfile}>
                    <div className="customers-form-grid">
                        {(
                        [
                            ["billing_name", "Billing name", true, 200],
                            ["legal_registered_name", "Legal registered name", false, 250],
                            ["gstin", "GSTIN", false, 15],
                            ["pan", "PAN", false, 10],
                            ["address_line_1", "Address line 1", true, 300],
                            ["address_line_2", "Address line 2", false, 300],
                            ["area_locality", "Area / locality", false, 200],
                            ["city", "City", true, 120],
                            ["state", "State", true, 120],
                            ["pin_code", "PIN code", true, 20],
                            ["country", "Country", true, 120],
                            ["contact_name", "Contact name", false, 200],
                            ["contact_phone", "Contact phone", false, 50],
                            ["contact_email", "Contact email", false, 254],
                        ] as const
                        ).map(([key, label, required, maxLength]) => (
                        <label className="customers-field" key={key}>
                            <span>
                            {label}
                            {required && <b> *</b>}
                            </span>
                            <input
                            value={draft[key]}
                            required={required}
                            maxLength={maxLength}
                            onChange={(e) =>
                                setDraft((d) => ({ ...d, [key]: e.target.value }))
                            }
                            />
                        </label>
                        ))}
                        <label className="customers-field">
                        <span>
                            GST registration type{(draft.gstin || draft.pan) && <b> *</b>}
                        </span>
                        <select
                            value={draft.gst_registration_type}
                            required={Boolean(draft.gstin || draft.pan)}
                            onChange={(e) =>
                            setDraft((d) => ({
                                ...d,
                                gst_registration_type: e.target.value as
                                | GstRegistrationType
                                | "",
                            }))
                            }
                        >
                            <option value="">Select registration type</option>
                            {gstTypes.map((t) => (
                            <option key={t} value={t}>
                                {t[0]?.toUpperCase() + t.slice(1)}
                            </option>
                            ))}
                        </select>
                        </label>
                    </div>
                    {formError && (
                        <p className="customers-inline-error" role="alert">
                        {formError}
                        </p>
                    )}
                    <div className="customers-modal-actions">
                        <button
                        type="button"
                        className="customers-secondary-button"
                        onClick={() => setEditing(undefined)}
                        disabled={saving}
                        >
                        Cancel
                        </button>
                        <button
                        type="submit"
                        className="customers-primary-button"
                        disabled={saving}
                        >
                        {saving ? "Saving…" : "Save profile"}
                        </button>
                    </div>
                    </form>
                </section>
                </div>
            )}
            {configOpen && (
                <div className="customers-modal-backdrop">
                <section
                    className="customers-modal"
                    role="dialog"
                    aria-modal="true"
                    aria-labelledby="billing-config-title"
                >
                    <div className="customers-modal-heading">
                    <div>
                        <h2 id="billing-config-title">
                        {branchId
                            ? "Branch billing configuration"
                            : "Customer billing default"}
                        </h2>
                        <p>Changes are recorded with the reason you provide.</p>
                    </div>
                    <button
                        type="button"
                        onClick={() => setConfigOpen(false)}
                        aria-label="Close"
                        disabled={saving}
                    >
                        ×
                    </button>
                    </div>
                    <form onSubmit={saveConfiguration}>
                    {branchId && (
                        <label className="customers-field">
                        <span>Billing mode</span>
                        <select
                            value={configMode}
                            onChange={(e) => {
                            setConfigMode(
                                e.target.value as "inherit_parent" | "independent"
                            );
                            if (e.target.value === "inherit_parent") setConfigProfile("");
                            }}
                        >
                            <option value="inherit_parent">Inherit parent billing</option>
                            <option value="independent">Use branch-specific billing</option>
                        </select>
                        </label>
                    )}
                    {(!branchId || configMode === "independent") && (
                        <label className="customers-field">
                        <span>
                            {branchId
                            ? "Branch default profile"
                            : "Customer default profile"}
                        </span>
                        <select
                            value={configProfile}
                            onChange={(e) => setConfigProfile(e.target.value)}
                        >
                            <option value="">
                            {branchId ? "Select a branch profile" : "No default (clear)"}
                            </option>
                            {activeProfiles.map((p) => (
                            <option key={p.id} value={p.id}>
                                {p.billing_name}
                            </option>
                            ))}
                        </select>
                        </label>
                    )}
                    <label className="customers-field">
                        <span>
                        Reason <b>*</b>
                        </span>
                        <textarea
                        rows={3}
                        value={reason}
                        onChange={(e) => setReason(e.target.value)}
                        required
                        maxLength={1000}
                        />
                    </label>
                    <div className="customers-modal-actions">
                        <button
                        type="button"
                        className="customers-secondary-button"
                        onClick={() => setConfigOpen(false)}
                        disabled={saving}
                        >
                        Cancel
                        </button>
                        <button
                        type="submit"
                        className="customers-primary-button"
                        disabled={saving || !reason.trim() || (!!branchId && configMode === "independent" && !configProfile)}
                        >
                        {saving ? "Saving…" : "Save configuration"}
                        </button>
                    </div>
                    </form>
                </section>
                </div>
            )}
            </section>
    );
}
