import { useEffect, useMemo, useState }                                                from "react";
import { Search, UsersRound, ChevronLeft, ChevronRight, RefreshCw, SlidersHorizontal } from "lucide-react";
import { useAuth }                                                                     from "../../../app/useAuth";
import { getCustomerClassifications, getCustomers }                                    from "../api/customers.api";
import type { BusinessClassification, Customer, CustomerStatus, CustomerType }         from "../types/customer.types";
import { Link }                                                                        from "react-router-dom";
import { hasModulePermission }                                                         from "../../../app/permissions/permissions";

const PAGE_SIZE = 25;
const statusOptions: Array<{ label: string; value: "all" | CustomerStatus }> = [
    { label: "All statuses", value: "all"      },
    { label: "Active"      , value: "active"   },
    { label: "Inactive"    , value: "inactive" },
    { label: "Archived"    , value: "archived" },
];

function customerName(customer: Customer) {
    if (customer.customer_type === "business") return customer.business_name || "Unnamed business";
    return [customer.first_name, customer.middle_name, customer.last_name].filter(Boolean).join(" ") || "Unnamed customer";
}

function formatDate(value: string) {
    const date = new Date(value);
    return Number.isNaN(date.getTime()) ? "—" : new Intl.DateTimeFormat("en-IN", { day: "2-digit", month: "short", year: "numeric" }).format(date);
}

export function CustomersPage() {
    const { session, admin } = useAuth();
    const token              = session?.access_token;
    const canManageCustomers = hasModulePermission(admin, "customers", "manage");

    const [customers             , setCustomers             ] = useState<Customer[]>([]);
    const [classifications       , setClassifications       ] = useState<BusinessClassification[]>([]);
    const [searchInput           , setSearchInput           ] = useState("");
    const [search                , setSearch                ] = useState("");
    const [type                  , setType                  ] = useState<"all" | CustomerType>("all");
    const [status                , setStatus                ] = useState<"all" | CustomerStatus>("all");
    const [classificationId      , setClassificationId      ] = useState("");
    const [page                  , setPage                  ] = useState(1);
    const [total                 , setTotal                 ] = useState(0);
    const [totalPages            , setTotalPages            ] = useState(0);
    const [loading               , setLoading               ] = useState(true);
    const [classificationsLoading, setClassificationsLoading] = useState(true);
    const [error                 , setError                 ] = useState("");
    const [filterError           , setFilterError           ] = useState("");
    const [refreshKey            , setRefreshKey            ] = useState(0);

    useEffect(() => {
        const timer = window.setTimeout(() => setSearch(searchInput.trim()), 300);
        return () => window.clearTimeout(timer);
    }, [searchInput]);

    useEffect(() => { setPage(1); }, [search, type, status, classificationId]);

    useEffect(() => {
        if (!token) return;
        let active = true;
        getCustomerClassifications(token)
            .then((response) => { if (active) setClassifications(response.classifications ?? []); })
            .catch((cause: unknown) => { if (active) setFilterError(cause instanceof Error ? cause.message : "Unable to load business classifications."); })
            .finally(() => { if (active) setClassificationsLoading(false); });
        return () => { active = false; };
    }, [token]);

    useEffect(() => {
        if (!token) return;
        let active = true;
        setLoading(true);
        setError("");
        getCustomers(token, {
            ...(search ? { search } : {}),
            ...(type === "all" ? {} : { type }),
            ...(status === "all" ? {} : { status }),
            ...(classificationId ? { classification_id: classificationId } : {}),
            page,
            page_size: PAGE_SIZE,
        })
            .then((response) => {
                if (!active) return;
                setCustomers(response.customers ?? []);
                setTotal(response.pagination?.total ?? 0);
                setTotalPages(response.pagination?.total_pages ?? 0);
            })
            .catch((cause: unknown) => { if (active) setError(cause instanceof Error ? cause.message : "Unable to load customers."); })
            .finally(() => { if (active) setLoading(false); });
        return () => { active = false; };
    }, [token, search, type, status, classificationId, page, refreshKey]);

    const classificationNames = useMemo(() => new Map(classifications.map((item) => [item.id, item.name])), [classifications]);
    const showingFrom         = total === 0 ? 0 : (page - 1) * PAGE_SIZE + 1;
    const showingTo           = Math.min(page * PAGE_SIZE, total);

    function clearFilters() {
        setSearchInput("");
        setSearch("");
        setType("all");
        setStatus("all");
        setClassificationId("");
    }

    return (
      <div className="customers-workspace">
        <header className="customers-page-heading">
          <div>
            <div className="customers-eyebrow"><UsersRound size={15} /> CUSTOMER RELATIONSHIPS</div>
            <h1>Customers</h1>
            <p>Manage individual and business customer records in one place.</p>
          </div>
          <div className="customers-heading-meta">
            <span className="customers-record-count">{loading ? "Updating records…" : `${total.toLocaleString("en-IN")} records`}</span>
            {canManageCustomers && <Link className="customers-add-button" to="/customers/new">+ Add customer</Link>}
          </div>
        </header>

        <section className="customers-panel" aria-label="Customer directory">
          <div className="customers-toolbar">
            <div className="customers-toolbar-title">
              <div><h2>Customer directory</h2><p>Search and filter your customer master.</p></div>
            </div>
            <label className="customers-search">
              <Search size={16} aria-hidden="true" />
              <input value={searchInput} onChange={(event) => setSearchInput(event.target.value)} placeholder="Search name or customer code" aria-label="Search customers" maxLength={100} />
              {searchInput && <button type="button" onClick={() => setSearchInput("")} aria-label="Clear search">×</button>}
            </label>
          </div>

          <div className="customers-filters">
            <div className="customers-filter-label"><SlidersHorizontal size={14} /> FILTERS</div>
            <label><span>Customer type</span><select value={type} onChange={(event) => setType(event.target.value as "all" | CustomerType)}><option value="all">All types</option><option value="individual">Individual</option><option value="business">Business</option></select></label>
            <label><span>Status</span><select value={status} onChange={(event) => setStatus(event.target.value as "all" | CustomerStatus)}>{statusOptions.map((option) => <option key={option.value} value={option.value}>{option.label}</option>)}</select></label>
            <label><span>Classification</span><select value={classificationId} onChange={(event) => setClassificationId(event.target.value)} disabled={classificationsLoading}><option value="">All classifications</option>{classifications.map((item) => <option key={item.id} value={item.id}>{item.name}</option>)}</select></label>
            {(searchInput || type !== "all" || status !== "all" || classificationId) && <button className="customers-clear-filters" type="button" onClick={clearFilters}>Clear filters</button>}
            {filterError && <span className="customers-filter-error" role="status">Classification filter unavailable</span>}
          </div>

          {error ? (
            <div className="customers-state customers-state--error" role="alert">
              <strong>We couldn't load your customers</strong><p>{error}</p>
              <button type="button" className="product-button product-button-secondary" onClick={() => setRefreshKey((current) => current + 1)}> <RefreshCw size={15} /> Retry</button>
            </div>
          ) : loading ? (
            <div className="customers-state" role="status"><span className="customers-loader" /><strong>Loading customer records</strong><p>Fetching the latest customer directory…</p></div>
          ) : customers.length === 0 ? (
            <div className="customers-state">
              <span className="customers-empty-icon"><UsersRound size={22} /></span>
              <strong>{search || type !== "all" || status !== "all" || classificationId ? "No matching customers" : "No customers yet"}</strong>
              <p>{search || type !== "all" || status !== "all" || classificationId ? "Try adjusting your search or filters." : "Customer records will appear here once they are created."}</p>
              {(search || type !== "all" || status !== "all" || classificationId) && <button type="button" className="customers-clear-empty" onClick={clearFilters}>Clear all filters</button>}
            </div>
          ) : (
            <>
              <div className="customers-table-wrap">
                <table className="customers-table">
                  <thead><tr><th>Customer</th><th>Customer code</th><th>Type</th><th>Classification</th><th>Status</th><th>Created</th></tr></thead>
                  <tbody>{customers.map((customer) => (
                    <tr key={customer.id}>
                      <td><Link className="customers-name-link" to={`/customers/${encodeURIComponent(customer.id)}`}><div className="customers-name-cell"><span className={`customers-avatar customers-avatar--${customer.customer_type}`}>{customer.customer_type === "business" ? customer.business_name?.charAt(0) || "B" : customer.first_name?.charAt(0) || "I"}</span><div><strong>{customerName(customer)}</strong>{customer.customer_type === "business" && customer.legal_registered_name && customer.legal_registered_name !== customer.business_name && <small>{customer.legal_registered_name}</small>}</div></div></Link></td>
                      <td><span className="customers-code">{customer.customer_code}</span></td>
                      <td><span className="customers-type">{customer.customer_type === "business" ? "Business" : "Individual"}</span></td>
                      <td>{customer.business_classification_id ? classificationNames.get(customer.business_classification_id) || "Unavailable" : "—"}</td>
                      <td><span className={`customers-status customers-status--${customer.status}`}>{customer.status}</span></td>
                      <td>{formatDate(customer.created_at)}</td>
                    </tr>
                  ))}</tbody>
                </table>
              </div>
              <div className="customers-mobile-list">
                {customers.map((customer) => <article className="customers-mobile-card" key={customer.id}>
                  <div className="customers-mobile-card-top"><Link className="customers-name-link" to={`/customers/${encodeURIComponent(customer.id)}`}><div className="customers-name-cell"><span className={`customers-avatar customers-avatar--${customer.customer_type}`}>{customer.customer_type === "business" ? customer.business_name?.charAt(0) || "B" : customer.first_name?.charAt(0) || "I"}</span><div><strong>{customerName(customer)}</strong><small>{customer.customer_code}</small></div></div></Link><span className={`customers-status customers-status--${customer.status}`}>{customer.status}</span></div>
                  <div className="customers-mobile-meta"><span>{customer.customer_type === "business" ? "Business" : "Individual"}</span><span>{customer.business_classification_id ? classificationNames.get(customer.business_classification_id) || "Unavailable" : "No classification"}</span><span>Created {formatDate(customer.created_at)}</span></div>
                </article>)}
              </div>
              <footer className="customers-pagination">
                <span>Showing <strong>{showingFrom}–{showingTo}</strong> of <strong>{total.toLocaleString("en-IN")}</strong> customers</span>
                <div><button type="button" aria-label="Previous page" disabled={page <= 1} onClick={() => setPage((current) => Math.max(1, current - 1))}><ChevronLeft size={16} /> Previous</button><span>Page {page} of {Math.max(totalPages, 1)}</span><button type="button" aria-label="Next page" disabled={page >= totalPages} onClick={() => setPage((current) => Math.min(totalPages, current + 1))}>Next <ChevronRight size={16} /></button></div>
              </footer>
            </>
          )}
        </section>
      </div>
  );
}
