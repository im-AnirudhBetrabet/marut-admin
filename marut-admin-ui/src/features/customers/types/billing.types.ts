export type GstRegistrationType  = "regular" | "composition" | "unregistered" | "other";
export type BillingProfileStatus = "active" | "inactive";

export type BillingProfile = {
  id                    : string;
  customer_id          ?: string;
  branch_id            ?: string | null;
  billing_name          : string;
  legal_registered_name?: string | null;
  gstin                ?: string | null;
  pan                  ?: string | null;
  gst_registration_type?: GstRegistrationType | null;
  address_line_1        : string;
  address_line_2       ?: string | null;
  area_locality        ?: string | null;
  city                  : string;
  state                 : string;
  pin_code              : string;
  country               : string;
  contact_name         ?: string | null;
  contact_phone        ?: string | null;
  contact_email        ?: string | null;
  status                : BillingProfileStatus;
  created_at           ?: string;
  updated_at           ?: string;
};
export type BillingProfileInput = Omit<BillingProfile, "id" | "customer_id" | "branch_id" | "status" | "created_at" | "updated_at">;
export type BillingConfiguration = {
  default_billing_profile_id: string | null;
  effective_profile         : BillingProfile | null;
  source                   ?: "customer" | "branch" | "parent" | null;
};
export type BranchBillingConfiguration = BillingConfiguration & {
  billing_mode                     : "inherit_parent" | "independent";
  parent_default_billing_profile_id: string | null;
};
