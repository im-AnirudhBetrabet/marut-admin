import { useCallback, useEffect, useState, type FormEvent }               from "react";
import { ChevronDown, ChevronUp, Clock3, CreditCard, Plus, RefreshCw, X } from "lucide-react";
import { useAuth }                                                        from "../../../app/useAuth";
import { hasGranularPermission }                                          from "../../../app/permissions/granular-permissions";
import {
    createPaymentTermOption, getBranchCommercial, getBranchCommercialHistory, getBranchCreditLimitHistory,
    getCustomerCommercial, getCustomerCreditLimitHistory, getPaymentTermOptions, setBranchCreditLimit,
    setBranchPaymentTerms, setCustomerCreditLimit, setCustomerPaymentTerms, setPaymentTermOptionStatus,
    updatePaymentTermOption,
} from "../api/commercial.api";
import type { BranchCommercialHistoryEntry, BranchCommercialResponse, CommercialConfiguration, CreditLimitHistoryEntry, PaymentTermOption, PaymentTermOptionInput, PaymentTermType } from "../types/commercial.types";

type Props                                        = { customerId: string; token: string; canManage: boolean; ownerStatus: string; ownerName: string; branchId?: string };
const termLabels: Record<PaymentTermType, string> = { due_immediately: "Due immediately", due_on_delivery: "Due on delivery", net_days: "Net days", fixed_day_monthly: "Fixed day monthly", custom: "Custom" };
const money                                       = (value: number | string | null | undefined) => value == null ? "No configured limit" : Number(value) === 0 ? "₹0 — no credit" : new Intl.NumberFormat("en-IN", { style: "currency", currency: "INR", maximumFractionDigits: 2 }).format(Number(value));
const dateTime                                    = (value: string) => { const date = new Date(value); return Number.isNaN(date.getTime()) ? "—" : new Intl.DateTimeFormat("en-IN", { dateStyle: "medium", timeStyle: "short" }).format(date); };
const emptyOption: PaymentTermOptionInput         = { 
    name              : "", 
    term_type         : "due_immediately", 
    net_days          : null, 
    monthly_due_day   : null, 
    last_day_of_month : false, 
    due_month_offset  : 0, 
    custom_description: null
};

function optionSummary(option?: PaymentTermOption | null) {
    if (!option) {
        return "No payment terms configured";
    }
    if (option.custom_description) {
        return option.custom_description;
    }
    if (option.term_type === "net_days") {
        return `Net ${option.net_days} days`;
    }
    if (option.term_type === "fixed_day_monthly") {
        return `Due ${option.last_day_of_month ? "on the last day" : `on day ${option.monthly_due_day}`} of the ${option.due_month_offset ? "following" : "current"} month`;
    }
    return termLabels[option.term_type];
}
function historyAmount(value: unknown) { return value == null ? "No configured limit" : money(Number(value)); }

export function CommercialSettingsPanel({ customerId, token, canManage, ownerStatus, ownerName, branchId }: Props) {
    const { admin } = useAuth();
    const canManageCredit = hasGranularPermission(admin, "customers.credit_limits.manage");
    const archived = ownerStatus === "archived";
    
    const [options, setOptions              ] = useState<PaymentTermOption[]>([]);
    const [customerConfig, setCustomerConfig] = useState<CommercialConfiguration | null>(null);
    const [branchConfig  , setBranchConfig  ] = useState<BranchCommercialResponse | null>(null);
    const [creditHistory , setCreditHistory ] = useState<CreditLimitHistoryEntry[]>([]);
    const [configHistory , setConfigHistory ] = useState<BranchCommercialHistoryEntry[]>([]);
    const [loading       , setLoading       ] = useState(true);
    const [error         , setError         ] = useState("");
    const [notice        , setNotice        ] = useState("");
    const [refresh       , setRefresh       ] = useState(0);
    const [termId        , setTermId        ] = useState("");
    const [customTerms   , setCustomTerms   ] = useState("");
    const [termsMode     , setTermsMode     ] = useState<"inherit_parent" | "independent">("inherit_parent");
    const [creditMode    , setCreditMode    ] = useState<"inherit_parent" | "independent">("inherit_parent");
    const [creditAmount  , setCreditAmount  ] = useState("");
    const [termsReason   , setTermsReason   ] = useState("");
    const [creditReason  , setCreditReason  ] = useState("");
    const [savingTerms   , setSavingTerms   ] = useState(false);
    const [savingCredit  , setSavingCredit  ] = useState(false);
    const [showHistory   , setShowHistory   ] = useState(false);
    const [showCatalogue , setShowCatalogue ] = useState(false);
    const [showOptionForm, setShowOptionForm] = useState(false);
    const [editingOption , setEditingOption ] = useState<PaymentTermOption | null>(null);
    const [optionDraft   , setOptionDraft   ] = useState<PaymentTermOptionInput>(emptyOption);
    const [savingOption  , setSavingOption  ] = useState(false);
    const [optionError   , setOptionError   ] = useState("");

    const load = useCallback(async () => {
        setLoading(true); setError(""); setNotice("");
        try {
            const [optionResult] = await Promise.all([getPaymentTermOptions(token, true)]);
            setOptions(optionResult.payment_term_options ?? []);
            if (branchId) {
                const [commercial, credit, history] = await Promise.all([
                    getBranchCommercial(token, customerId, branchId),
                    getBranchCreditLimitHistory(token, customerId, branchId),
                    getBranchCommercialHistory(token, customerId, branchId),
                ]);
                setBranchConfig(commercial); setCreditHistory(credit.history ?? []); setConfigHistory(history.history ?? []);
                setTermsMode(commercial.payment_terms.mode); setCreditMode(commercial.credit_limit.mode);
                const effective = commercial.payment_terms.effective;
                setTermId(effective?.payment_term_option_id ?? commercial.payment_terms.retained_independent?.payment_term_option_id ?? "");
                setCustomTerms(effective?.custom_payment_terms ?? commercial.payment_terms.retained_independent?.custom_payment_terms ?? "");
                setCreditAmount(commercial.credit_limit.amount == null ? "" : String(commercial.credit_limit.amount));
            } else {
                const [commercial, history] = await Promise.all([getCustomerCommercial(token, customerId), getCustomerCreditLimitHistory(token, customerId)]);
                setCustomerConfig(commercial.commercial_configuration); setCreditHistory(history.history ?? []);
                setTermId(commercial.commercial_configuration?.payment_term_option_id ?? "");
                setCustomTerms(commercial.commercial_configuration?.custom_payment_terms ?? "");
                setCreditAmount(commercial.commercial_configuration?.credit_limit_amount == null ? "" : String(commercial.commercial_configuration.credit_limit_amount));
            }
        } catch (cause) { setError(cause instanceof Error ? cause.message : "Unable to load commercial settings."); }
        finally { setLoading(false); }
    }, [token, customerId, branchId, refresh]);

    useEffect(() => { void load(); }, [load]);

    const effectiveTerms      = branchId ? branchConfig?.payment_terms.effective : customerConfig;
    const effectiveOption     = effectiveTerms?.payment_term_options ?? options.find((option) => option.id === effectiveTerms?.payment_term_option_id) ?? null;
    const inheritedCredit     = branchId ? creditMode === "inherit_parent" : false;
    const summaryCreditLimit  = branchId ? branchConfig?.credit_limit.amount : customerConfig?.credit_limit_amount;
    const summaryPaymentTerms = effectiveTerms?.custom_payment_terms?.trim() || optionSummary(effectiveOption);
    const paymentTermsSource  = branchId ? (branchConfig?.payment_terms.source === "parent" ? "Inherited from customer" : "Branch-specific") : "Customer configuration";
    const creditLimitSource   = branchId ? (branchConfig?.credit_limit.source === "parent" ? "Inherited from customer" : "Branch-specific") : "Customer configuration";

    async function saveTerms(event: FormEvent<HTMLFormElement>) {
        event.preventDefault(); if (!canManage || archived || savingTerms) return;
        setSavingTerms(true); setError(""); setNotice("");
        try {
            if (branchId) {
                const why = termsReason.trim(); if (!why) { setError("A reason is required for branch payment-term changes."); return; }
                await setBranchPaymentTerms(token, customerId, branchId, termsMode === "inherit_parent"
                    ? { payment_terms_mode: "inherit_parent", reason: why }
                    : { payment_terms_mode: "independent", payment_term_option_id: termId || null, custom_payment_terms: customTerms.trim() || null, reason: why });
                setNotice("Branch payment terms updated.");
            } else {
                await setCustomerPaymentTerms(token, customerId, { payment_term_option_id: termId || null, custom_payment_terms: customTerms.trim() || null });
                setNotice("Customer payment terms updated.");
            }
            setTermsReason(""); setRefresh((v) => v + 1);
        } catch (cause) { setError(cause instanceof Error ? cause.message : "Unable to save payment terms."); }
        finally { setSavingTerms(false); }
    }

    async function saveCredit(event: FormEvent<HTMLFormElement>) {
        event.preventDefault(); if (!canManageCredit || archived || savingCredit) return;
        const why = creditReason.trim(); if (!why) { setError("A reason is required for every credit-limit change."); return; }
        const amount = creditAmount.trim() === "" ? null : Number(creditAmount);
        if (amount !== null && (!Number.isFinite(amount) || amount < 0 || amount > 9999999999.99 || Math.round(amount * 100) !== amount * 100)) { setError("Enter a valid INR amount with up to two decimal places."); return; }
        setSavingCredit(true); setError(""); setNotice("");
        try {
            if (branchId) await setBranchCreditLimit(token, customerId, branchId, creditMode === "inherit_parent"
                ? { credit_limit_mode: "inherit_parent", reason: why }
                : { credit_limit_mode: "independent", credit_limit_amount: amount, reason: why });
            else await setCustomerCreditLimit(token, customerId, { credit_limit_amount: amount, reason: why });
            setNotice("Credit limit updated."); setCreditReason(""); setRefresh((v) => v + 1);
        } catch (cause) { setError(cause instanceof Error ? cause.message : "Unable to save credit limit."); }
        finally { setSavingCredit(false); }
    }

    function startOption(option?: PaymentTermOption) {
        setShowOptionForm(true);
        setEditingOption(option ?? null);
        setOptionDraft(option ? { name: option.name, term_type: option.term_type, net_days: option.net_days, monthly_due_day: option.monthly_due_day, last_day_of_month: option.last_day_of_month, due_month_offset: option.due_month_offset, custom_description: option.custom_description } : { ...emptyOption });
        setOptionError("");
    }
    async function saveOption(event: FormEvent<HTMLFormElement>) {
        event.preventDefault(); if (savingOption) return;
        const draft = { ...optionDraft, name: optionDraft.name.trim(), custom_description: optionDraft.custom_description?.trim() || null };
        if (!draft.name) { setOptionError("Name is required."); return; }
        if (draft.term_type === "net_days" && (!draft.net_days || draft.net_days < 1 || !Number.isInteger(draft.net_days))) { setOptionError("Net days must be a positive integer."); return; }
        if (draft.term_type === "fixed_day_monthly" && !draft.last_day_of_month && (!draft.monthly_due_day || draft.monthly_due_day < 1 || draft.monthly_due_day > 31)) { setOptionError("Choose a due day from 1 to 31 or the last day of the month."); return; }
        if (draft.term_type === "custom" && !draft.custom_description) { setOptionError("Custom terms require a description."); return; }
        const payload: PaymentTermOptionInput = { name: draft.name, term_type: draft.term_type };
        if (draft.term_type === "net_days") payload.net_days = draft.net_days ?? null;
        if (draft.term_type === "fixed_day_monthly") { payload.monthly_due_day = draft.last_day_of_month ? null : draft.monthly_due_day ?? null; payload.last_day_of_month = !!draft.last_day_of_month; payload.due_month_offset = draft.due_month_offset ?? 0; }
        if (draft.custom_description) payload.custom_description = draft.custom_description;
        setSavingOption(true); setOptionError("");
        try {
            if (editingOption) await updatePaymentTermOption(token, editingOption.id, payload);
            else await createPaymentTermOption(token, payload);
            setEditingOption(null); setShowOptionForm(false); setOptionDraft(emptyOption); setRefresh((v) => v + 1);
        } catch (cause) { setOptionError(cause instanceof Error ? cause.message : "Unable to save payment-term option."); }
        finally { setSavingOption(false); }
    }
    async function toggleOption(option: PaymentTermOption) {
        if (!canManage || archived) return;
        try { await setPaymentTermOptionStatus(token, option.id, !option.is_active); setRefresh((v) => v + 1); }
        catch (cause) { setError(cause instanceof Error ? cause.message : "Unable to update option status."); }
    }

    if (loading) return <section className="customers-detail-panel commercial-panel"><div className="commercial-loading"><span className="customers-loader" /> Loading commercial settings…</div></section>;
    const readOnlyNote = archived ? <p className="customers-readonly-note">Archived {branchId ? "branches" : "customers"} are read-only.</p> : null;

    return <section className="customers-detail-panel commercial-panel">
        <div className="customers-detail-panel-heading"><div><h2>Payment terms &amp; credit limits</h2><p>Commercial configuration for {ownerName}. No utilization or receivables are calculated here.</p></div><button type="button" className="customers-icon-button" aria-label="Refresh commercial settings" onClick={() => setRefresh(v => v + 1)}><RefreshCw size={14} /></button></div>
        {error && <p className="customers-inline-error" role="alert">{error}</p>}{notice && <p className="commercial-notice" role="status">{notice}</p>}
        <div className="commercial-summary" aria-label="Commercial overview">
            <article className="commercial-summary-card">
                <div className="commercial-summary-label"><CreditCard size={15} /><span>Credit limit</span></div>
                <strong>{money(summaryCreditLimit)}</strong>
                <small>{creditLimitSource}</small>
            </article>
            <article className="commercial-summary-card">
                <div className="commercial-summary-label"><Clock3 size={15} /><span>Payment terms</span></div>
                <strong>{summaryPaymentTerms}</strong>
                <small>{paymentTermsSource}</small>
            </article>
        </div>
        <div className="commercial-section">
            <div className="commercial-section-title"><Clock3 size={16} /><div><h3>Payment terms</h3><p>{branchId ? "Payment terms can inherit independently from the parent customer." : "Choose the default payment terms for this customer."}</p></div></div>
            <form onSubmit={saveTerms} className="commercial-form">
                {branchId && <div className="commercial-mode-switch"><label><input type="radio" name={`terms-mode-${branchId}`} checked={termsMode === "inherit_parent"} onChange={() => setTermsMode("inherit_parent")} disabled={!canManage || archived} /> Inherit parent</label><label><input type="radio" name={`terms-mode-${branchId}`} checked={termsMode === "independent"} onChange={() => setTermsMode("independent")} disabled={!canManage || archived} /> Set independently</label></div>}
                {branchId && termsMode === "inherit_parent" ? <div className="commercial-inherited"><span>Inherited from parent customer</span><strong>{optionSummary(effectiveOption)}</strong><small>Changes to parent payment terms will apply to this branch.</small></div> : <>
                    <label className="customers-field"><span>Payment-term option</span><select value={termId} onChange={e => setTermId(e.target.value)} disabled={!canManage || archived}><option value="">No payment terms configured</option>{options.map(option => <option key={option.id} value={option.id} disabled={!option.is_active && option.id !== effectiveTerms?.payment_term_option_id}>{option.name}{!option.is_active ? " (Inactive — existing assignment)" : ""}</option>)}</select></label>
                    <label className="customers-field"><span>Display wording override (optional)</span><input value={customTerms} onChange={e => setCustomTerms(e.target.value)} maxLength={500} placeholder="e.g. Payment due on the 5th of each month" disabled={!canManage || archived} /></label>
                    {termId && <p className="commercial-hint">Structured payment-term values remain calculation inputs. Custom wording is shown to staff when provided.</p>}
                </>}
                {branchId && <label className="customers-field"><span>Reason for change <b>*</b></span><textarea value={termsReason} onChange={e => setTermsReason(e.target.value)} maxLength={500} rows={2} required disabled={!canManage || archived} /></label>}
                <div className="commercial-actions">{canManage && !archived && <button className="customers-primary-button" type="submit" disabled={savingTerms || (!!branchId && termsMode === "independent" && !termId && !customTerms.trim())}>{savingTerms ? "Saving…" : "Save payment terms"}</button>}{canManage && !archived && !branchId && <button type="button" className="customers-secondary-button" onClick={() => setShowCatalogue(v => !v)}>{showCatalogue ? "Hide options" : "Manage payment-term options"}</button>}</div>
            </form>
            {branchId && branchConfig?.payment_terms.retained_independent && termsMode === "inherit_parent" && <p className="commercial-hint">Previous independent terms are retained in configuration history. Select an option explicitly when switching back to independent mode.</p>}
            {!branchId && !canManage && <p className="customers-readonly-note">You have view-only access to payment terms.</p>}
        </div>

        {!branchId && showCatalogue && canManage && !archived && <div className="commercial-catalogue">
            <div className="commercial-catalogue-heading"><h3>Payment-term options</h3><button type="button" className="customers-secondary-button" onClick={() => startOption()}><Plus size={13} /> Add option</button></div>
            {options.map(option => <div className="commercial-option-row" key={option.id}><div><strong>{option.name}</strong><small>{optionSummary(option)}{!option.is_active ? " · Inactive" : ""}</small></div><button type="button" className="customers-secondary-button" onClick={() => startOption(option)}>Edit</button><button type="button" className="customers-secondary-button" onClick={() => void toggleOption(option)}>{option.is_active ? "Deactivate" : "Activate"}</button></div>)}
            {showOptionForm ? <form className="commercial-option-form" onSubmit={saveOption}>
                <div className="commercial-catalogue-heading"><h4>{editingOption ? "Edit option" : "New option"}</h4><button type="button" className="customers-icon-button" onClick={() => { setEditingOption(null); setOptionDraft(emptyOption); setShowOptionForm(false); }}><X size={14} /></button></div>
                <label className="customers-field"><span>Name <b>*</b></span><input value={optionDraft.name} onChange={e => setOptionDraft(v => ({ ...v, name: e.target.value }))} maxLength={120} required /></label>
                <label className="customers-field"><span>Term type <b>*</b></span><select value={optionDraft.term_type} onChange={e => setOptionDraft(v => ({ ...v, term_type: e.target.value as PaymentTermType }))}>{Object.entries(termLabels).map(([value, label]) => <option value={value} key={value}>{label}</option>)}</select></label>
                {optionDraft.term_type === "net_days" && <label className="customers-field"><span>Net days <b>*</b></span><input type="number" min="1" step="1" value={optionDraft.net_days ?? ""} onChange={e => setOptionDraft(v => ({ ...v, net_days: e.target.value ? Number(e.target.value) : null }))} required /></label>}
                {optionDraft.term_type === "fixed_day_monthly" && <><label className="customers-field"><span>Due day</span><input type="number" min="1" max="31" step="1" value={optionDraft.monthly_due_day ?? ""} onChange={e => setOptionDraft(v => ({ ...v, monthly_due_day: e.target.value ? Number(e.target.value) : null, last_day_of_month: false }))} disabled={optionDraft.last_day_of_month} /></label><label className="commercial-checkbox"><input type="checkbox" checked={!!optionDraft.last_day_of_month} onChange={e => setOptionDraft(v => ({ ...v, last_day_of_month: e.target.checked, monthly_due_day: null }))} /> Last day of month</label><label className="customers-field"><span>Due month</span><select value={optionDraft.due_month_offset ?? 0} onChange={e => setOptionDraft(v => ({ ...v, due_month_offset: Number(e.target.value) }))}><option value={0}>Current month</option><option value={1}>Following month</option></select></label></>}
                <label className="customers-field"><span>Custom display wording {optionDraft.term_type === "custom" ? "*" : "(optional)"}</span><textarea value={optionDraft.custom_description ?? ""} onChange={e => setOptionDraft(v => ({ ...v, custom_description: e.target.value || null }))} maxLength={500} rows={2} required={optionDraft.term_type === "custom"} /></label>
                {optionError && <p className="customers-inline-error" role="alert">{optionError}</p>}<div className="commercial-actions"><button type="button" className="customers-secondary-button" onClick={() => { setEditingOption(null); setOptionDraft(emptyOption); setShowOptionForm(false); }}>Cancel</button><button type="submit" className="customers-primary-button" disabled={savingOption}>{savingOption ? "Saving…" : "Save option"}</button></div>
            </form> : null}
        </div>}

        <div className="commercial-section">
            <div className="commercial-section-title"><CreditCard size={16} /><div><h3>Credit limit</h3><p>Limits are configuration only. Finance/Orders owns utilization and enforcement.</p></div></div>
            {branchId && <div className="commercial-mode-switch"><label><input type="radio" name={`credit-mode-${branchId}`} checked={creditMode === "inherit_parent"} onChange={() => setCreditMode("inherit_parent")} disabled={!canManageCredit || archived} /> Inherit parent</label><label><input type="radio" name={`credit-mode-${branchId}`} checked={creditMode === "independent"} onChange={() => setCreditMode("independent")} disabled={!canManageCredit || archived} /> Set independently</label></div>}
            {branchId && inheritedCredit && <div className="commercial-inherited"><span>Inherited from parent customer</span><strong>{money(branchConfig?.credit_limit.amount)}</strong><small>Branches inheriting the parent limit share the same credit pool.</small></div>}
            <form onSubmit={saveCredit} className="commercial-form">
                {(!branchId || !inheritedCredit) && <label className="customers-field"><span>{branchId ? "Branch credit limit (INR)" : "Customer credit limit (INR)"}</span><input type="number" min="0" max="9999999999.99" step="0.01" value={creditAmount} onChange={e => setCreditAmount(e.target.value)} placeholder="Leave blank for no configured limit" disabled={!canManageCredit || archived} /><small>Blank means no configured limit. Enter 0 to explicitly allow no credit.</small></label>}
                {canManageCredit && <label className="customers-field"><span>Reason for change <b>*</b></span><textarea value={creditReason} onChange={e => setCreditReason(e.target.value)} maxLength={500} rows={2} required disabled={archived} placeholder="Explain the approval or reason for this limit…" /></label>}
                {canManageCredit && !archived && <button type="submit" className="customers-primary-button" disabled={savingCredit}>{savingCredit ? "Saving…" : "Save credit limit"}</button>}
            </form>
            {!canManageCredit && <p className="customers-readonly-note">You do not have the granular permission to manage credit limits. You can still view the configured limit and its history.</p>}
            {branchId && !canManageCredit && !inheritedCredit && <p className="commercial-hint">Current branch setting: {money(branchConfig?.credit_limit.amount)} ({creditMode === "independent" ? "independent" : "inherited"}).</p>}
        </div>

        <div className="commercial-history">
            <button type="button" className="commercial-history-toggle" onClick={() => setShowHistory(v => !v)}>{showHistory ? <ChevronUp size={15} /> : <ChevronDown size={15} />} Credit-limit history ({creditHistory.length})</button>
            {showHistory && (creditHistory.length ? creditHistory.map(item => <div className="commercial-history-row" key={item.id}><div><strong>{historyAmount(item.new_limit)}</strong><small>{historyAmount(item.previous_limit)} → {historyAmount(item.new_limit)} · {item.reason}</small></div><time>{dateTime(item.changed_at)}</time></div>) : <p className="commercial-hint">No credit-limit changes recorded.</p>)}
            {branchId && <details className="commercial-config-history"><summary>Branch commercial configuration history ({configHistory.length})</summary>{configHistory.length ? configHistory.map(item => <div className="commercial-history-row" key={item.id}><div><strong>{item.payment_terms_mode ? `Payment terms: ${item.payment_terms_mode.replace("_", " ")}` : `Credit limit: ${item.credit_limit_mode?.replace("_", " ") ?? "updated"}`}</strong><small>{item.credit_limit_amount == null ? "No configured limit" : money(item.credit_limit_amount)} · {item.reason}</small></div><time>{dateTime(item.changed_at)}</time></div>) : <p className="commercial-hint">No branch configuration changes recorded.</p>}</details>}
        </div>
        {readOnlyNote}
    </section>;
}