export type CustomerType   = "individual" | "business";
export type CustomerStatus = "active" | "inactive" | "archived";

export type Customer = {
  id                        : string;
  customer_code             : string;
  customer_type             : CustomerType;
  first_name                : string | null;
  middle_name               : string | null;
  last_name                 : string | null;
  business_name             : string | null;
  legal_registered_name     : string | null;
  business_classification_id: string | null;
  status                    : CustomerStatus;
  created_at                : string;
  updated_at                : string;
  created_by                : string | null;
  updated_by                : string | null;
};

export type BusinessClassification = {
  id        : string;
  name      : string;
  is_active : boolean;
  created_at: string;
  updated_at: string;
};

export type CustomerListResponse = {
  customers: Customer[];
  pagination: {
    page       : number;
    page_size  : number;
    total      : number;
    total_pages: number;
  };
};

export type CustomerResponse = { 
  customer: Customer 
}
;
export type ClassificationsResponse = {
  classifications: BusinessClassification[];
};

export type CustomerListParams = {
  search           ?: string;
  type             ?: CustomerType;
  status           ?: CustomerStatus;
  classification_id?: string;
  page              : number;
  page_size         : number;
};

export type CustomerCreateInput = | { 
  customer_type: "individual"; 
  first_name   : string; 
  middle_name  : string | null; 
  last_name    : string 
} | { 
  customer_type             : "business"; 
  business_name             : string; 
  legal_registered_name     : string | null; 
  business_classification_id: string | null 
};

export type CustomerUpdateInput = | { 
  first_name ?: string; 
  middle_name?: string | null; 
  last_name  ?: string 
} | { 
  business_name        ?: string; 
  legal_registered_name?: string | null 
};

export type CustomerLifecycleInput      = { status: Exclude<CustomerStatus, "active"> | "active"; reason: string };
export type CustomerLifecycleTransition = Record<string, unknown>;
export type CustomerLifecycleResponse   = { lifecycle: CustomerLifecycleTransition; customer: Customer };