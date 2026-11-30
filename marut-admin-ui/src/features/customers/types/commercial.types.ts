export type PaymentTermType   = "due_immediately" | "due_on_delivery" | "net_days" | "fixed_day_monthly" | "custom";
export type PaymentTermOption = {
  id                : string; 
  name              : string; 
  term_type         : PaymentTermType; 
  net_days          : number | null;
  monthly_due_day   : number | null; 
  last_day_of_month : boolean; 
  due_month_offset  : number | null;
  custom_description: string | null; 
  is_active         : boolean; 
  created_at       ?: string; 
  updated_at       ?: string;
};

export type CommercialConfiguration = {
  customer_id          ?: string; 
  branch_id            ?: string; 
  payment_term_option_id: string | null;
  custom_payment_terms ?: string | null; 
  credit_limit_amount  ?: number | string | null;
  payment_term_options ?: PaymentTermOption | null;
};

export type CustomerCommercialResponse = { 
    customer_id             : string; 
    commercial_configuration: CommercialConfiguration | null 
};

export type BranchCommercialResponse = {
  customer_id  : string; 
  branch_id    : string;
  payment_terms: { 
    mode                : "inherit_parent" | "independent"; 
    source              : "parent" | "branch"; 
    effective           : CommercialConfiguration | null;
    retained_independent: { 
            payment_term_option_id: string | null; 
            custom_payment_terms  : string | null; 
            retained_at          ?: string 
        } | null 
  };
  credit_limit: { 
    mode     : "inherit_parent" | "independent"; 
    source   : "parent" | "branch";
    amount   : number | string | null; 
    semantics: "unlimited" | "configured" 
  };
  stored_configuration: CommercialConfiguration | null;
};

export type CreditLimitHistoryEntry = {
  id            : string;
  previous_limit: number | string | null;
  new_limit     : number | string | null;
  reason        : string;
  changed_at    : string;
  changed_by   ?: string | null;
};

export type BranchCommercialHistoryEntry = {
  id                 : string;
  payment_terms_mode : "inherit_parent" | "independent" | null;
  credit_limit_mode  : "inherit_parent" | "independent" | null;
  credit_limit_amount: number | string | null;
  reason             : string;
  changed_at         : string;
  changed_by        ?: string | null;
};

export type PaymentTermOptionInput = {
  name               : string; 
  term_type          : PaymentTermType; 
  net_days          ?: number | null; 
  monthly_due_day   ?: number | null;
  last_day_of_month ?: boolean; 
  due_month_offset  ?: number | null; 
  custom_description?: string | null;
};
