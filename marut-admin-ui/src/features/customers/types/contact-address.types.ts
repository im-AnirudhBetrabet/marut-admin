export type ContactPurpose = "general" | "orders" | "accounts" | "other";
export type AddressLabel = "head_office" | "billing" | "delivery" | "warehouse" | "other";

export type CustomerContact = {
  id: string;
  name: string;
  designation?: string | null;
  phone?: string | null;
  whatsapp?: string | null;
  email?: string | null;
  purpose?: ContactPurpose | null;
  is_primary?: boolean;
  is_deleted?: boolean;
  deleted_at?: string | null;
  created_at?: string;
  updated_at?: string;
};

export type CustomerAddress = {
  id: string;
  address_label: AddressLabel;
  address_line_1: string;
  address_line_2?: string | null;
  area_locality?: string | null;
  city: string;
  state: string;
  pin_code: string;
  country: string;
  landmark?: string | null;
  instructions?: string | null;
  is_default_billing?: boolean;
  is_default_delivery?: boolean;
  is_deleted?: boolean;
  deleted_at?: string | null;
  created_at?: string;
  updated_at?: string;
};

export type ContactInput = {
  name: string;
  designation?: string | null;
  phone?: string | null;
  whatsapp?: string | null;
  email?: string | null;
  purpose?: ContactPurpose;
  is_primary?: boolean;
};

export type AddressInput = {
  address_label: AddressLabel;
  address_line_1: string;
  address_line_2?: string | null;
  area_locality?: string | null;
  city: string;
  state: string;
  pin_code: string;
  country: string;
  landmark?: string | null;
  instructions?: string | null;
  is_default_billing?: boolean;
  is_default_delivery?: boolean;
};
