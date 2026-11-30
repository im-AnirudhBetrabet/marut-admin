import { useEffect, useState, type FormEvent }        from "react";
import { Link, useNavigate }                          from "react-router-dom";
import { ArrowLeft, Building2, UserRound }            from "lucide-react";
import { useAuth }                                    from "../../../app/useAuth";
import { createCustomer, getCustomerClassifications } from "../api/customers.api";
import type { BusinessClassification, CustomerType }  from "../types/customer.types";
import { ApiError }                                   from "../../../services/api/client";

export function CustomerCreatePage() {
  const { session } = useAuth();
  const navigate    = useNavigate();
  const token       = session?.access_token;
  const [customerType          , setCustomerType          ] = useState<CustomerType>("individual");
  const [firstName             , setFirstName             ] = useState("");
  const [middleName            , setMiddleName            ] = useState("");
  const [lastName              , setLastName              ] = useState("");
  const [businessName          , setBusinessName          ] = useState("");
  const [legalName             , setLegalName             ] = useState("");
  const [classificationId      , setClassificationId      ] = useState("");
  const [classifications       , setClassifications       ] = useState<BusinessClassification[]>([]);
  const [classificationError   , setClassificationError   ] = useState("");
  const [loadingClassifications, setLoadingClassifications] = useState(false);
  const [submitting            , setSubmitting            ] = useState(false);
  const [error                 , setError                 ] = useState("");
  const [fieldError            , setFieldError            ] = useState("");

  useEffect(() => {
    if (customerType !== "business" || !token) return;
    let active = true;
    setLoadingClassifications(true);
    getCustomerClassifications(token)
      .then((response) => { if (active) setClassifications(response.classifications ?? []); })
      .catch((cause: unknown) => { if (active) setClassificationError(cause instanceof Error ? cause.message : "Unable to load classifications."); })
      .finally(() => { if (active) setLoadingClassifications(false); });
    return () => { active = false; };
  }, [customerType, token]);

  async function handleSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!token || submitting) return;
    setError("");
    setFieldError("");
    const first = firstName.trim();
    const last = lastName.trim();
    const business = businessName.trim();
    if (customerType === "individual" && (!first || !last)) {
      setFieldError("First name and last name are required.");
      return;
    }
    if (customerType === "business" && !business) {
      setFieldError("Business name is required.");
      return;
    }

    setSubmitting(true);
    try {
      const customer = customerType === "individual"
        ? await createCustomer(token, {
          customer_type: "individual",
          first_name: first,
          middle_name: middleName.trim() || null,
          last_name: last,
        })
        : await createCustomer(token, {
          customer_type: "business",
          business_name: business,
          legal_registered_name: legalName.trim() || null,
          business_classification_id: classificationId || null,
        });
      navigate(`/customers/${encodeURIComponent(customer.id)}`, { replace: true, state: { created: true } });
    } catch (cause) {
      if (cause instanceof ApiError && cause.status === 409) {
        setError(cause.message || "This customer conflicts with an existing record. Please review the details.");
      } else {
        setError(cause instanceof Error ? cause.message : "Unable to create customer. Please try again.");
      }
    } finally {
      setSubmitting(false);
    }
  }

  return (
    <div className="customers-workspace customers-form-workspace">
      <Link to="/customers" className="customers-back-link"><ArrowLeft size={15} /> Back to customers</Link>
      <header className="customers-page-heading customers-form-heading">
        <div><div className="customers-eyebrow"><UserRound size={15} /> CUSTOMER RELATIONSHIPS</div><h1>Add customer</h1><p>Create an individual or business customer record.</p></div>
      </header>

      <form className="customers-form-panel" onSubmit={handleSubmit} noValidate>
        <div className="customers-form-section">
          <div className="customers-form-section-heading"><div><h2>Customer type</h2><p>Choose the type of record you want to create. This cannot be changed later.</p></div></div>
          <div className="customers-type-choice" role="radiogroup" aria-label="Customer type">
            <button type="button" role="radio" aria-checked={customerType === "individual"} className={customerType === "individual" ? "is-selected" : ""} onClick={() => { setCustomerType("individual"); setFieldError(""); setError(""); }}><UserRound size={19} /><span><strong>Individual</strong><small>Person or sole contact</small></span></button>
            <button type="button" role="radio" aria-checked={customerType === "business"} className={customerType === "business" ? "is-selected" : ""} onClick={() => { setCustomerType("business"); setFieldError(""); setError(""); }}><Building2 size={19} /><span><strong>Business</strong><small>Restaurant, retailer or organisation</small></span></button>
          </div>
        </div>

        <div className="customers-form-section">
          <div className="customers-form-section-heading"><div><h2>{customerType === "individual" ? "Personal details" : "Business details"}</h2><p>Fields marked with <span aria-hidden="true">*</span> are required.</p></div></div>
          {customerType === "individual" ? (
            <div className="customers-form-grid">
              <label className="customers-field"><span>First name <b>*</b></span><input autoComplete="given-name" value={firstName} onChange={(event) => setFirstName(event.target.value)} maxLength={120} required /></label>
              <label className="customers-field"><span>Middle name</span><input autoComplete="additional-name" value={middleName} onChange={(event) => setMiddleName(event.target.value)} maxLength={120} /></label>
              <label className="customers-field"><span>Last name <b>*</b></span><input autoComplete="family-name" value={lastName} onChange={(event) => setLastName(event.target.value)} maxLength={120} required /></label>
            </div>
          ) : (
            <div className="customers-form-grid">
              <label className="customers-field customers-field--wide"><span>Business / trading name <b>*</b></span><input autoComplete="organization" value={businessName} onChange={(event) => setBusinessName(event.target.value)} maxLength={200} required /></label>
              <label className="customers-field customers-field--wide"><span>Legal registered name</span><input value={legalName} onChange={(event) => setLegalName(event.target.value)} maxLength={200} /><small>Optional. Use the registered legal entity name if it differs from the trading name.</small></label>
              <label className="customers-field customers-field--wide"><span>Business classification</span><select value={classificationId} onChange={(event) => setClassificationId(event.target.value)} disabled={loadingClassifications}><option value="">No classification</option>{classifications.map((item) => <option key={item.id} value={item.id}>{item.name}</option>)}</select>{loadingClassifications && <small>Loading classifications…</small>}{classificationError && <small className="customers-field-error">{classificationError}</small>}</label>
            </div>
          )}
          {fieldError && <p className="customers-inline-error" role="alert">{fieldError}</p>}
          {error && <div className="customers-form-error" role="alert"><strong>Customer could not be created</strong><span>{error}</span></div>}
        </div>

        <footer className="customers-form-footer"><span>Customer code will be generated automatically.</span><div><Link className="customers-secondary-button" to="/customers">Cancel</Link><button className="customers-primary-button" type="submit" disabled={submitting}>{submitting ? "Creating…" : "Create customer"}</button></div></footer>
      </form>
    </div>
  );
}
