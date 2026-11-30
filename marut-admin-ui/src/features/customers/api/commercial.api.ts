import { apiRequest }                                                                                                                                                                           from "../../../services/api/client";
import type { BranchCommercialResponse, BranchCommercialHistoryEntry, CommercialConfiguration, CreditLimitHistoryEntry, CustomerCommercialResponse, PaymentTermOption, PaymentTermOptionInput } from "../types/commercial.types";

const optionsPath  = "/customers/payment-term-options";
const customerPath = (id: string) => `/customers/${encodeURIComponent(id)}/commercial`;
const branchPath   = (customerId: string, branchId: string) => `/customers/${encodeURIComponent(customerId)}/branches/${encodeURIComponent(branchId)}/commercial`;

export async function getPaymentTermOptions(token: string, includeInactive = false) {
  const query = includeInactive ? "?include_inactive=true" : "";
  return apiRequest<{ payment_term_options: PaymentTermOption[] }>(`${optionsPath}${query}`, {}, token);
}
export async function createPaymentTermOption(token: string, input: PaymentTermOptionInput) {
  const result = await apiRequest<{ payment_term_option: PaymentTermOption }>(optionsPath, { method: "POST", body: JSON.stringify(input) }, token);
  return result.payment_term_option;
}
export async function updatePaymentTermOption(token: string, id: string, input: Partial<PaymentTermOptionInput>) {
  const result = await apiRequest<{ payment_term_option: PaymentTermOption }>(`${optionsPath}/${encodeURIComponent(id)}`, { method: "PATCH", body: JSON.stringify(input) }, token);
  return result.payment_term_option;
}
export async function setPaymentTermOptionStatus(token: string, id: string, is_active: boolean) {
  const result = await apiRequest<{ payment_term_option: PaymentTermOption }>(`${optionsPath}/${encodeURIComponent(id)}/status`, { method: "PATCH", body: JSON.stringify({ is_active }) }, token);
  return result.payment_term_option;
}
export async function getCustomerCommercial(token: string, customerId: string) {
  return apiRequest<CustomerCommercialResponse>(customerPath(customerId), {}, token);
}
export async function setCustomerPaymentTerms(token: string, customerId: string, input: { payment_term_option_id: string | null; custom_payment_terms?: string | null }) {
  return apiRequest<{ commercial_configuration: CommercialConfiguration }>(`${customerPath(customerId)}/payment-terms`, { method: "PATCH", body: JSON.stringify(input) }, token);
}
export async function setCustomerCreditLimit(token: string, customerId: string, input: { credit_limit_amount: number | null; reason: string }) {
  return apiRequest<{ credit_limit: { customer_id: string; credit_limit_amount: number | null; changed: boolean } }>(`${customerPath(customerId)}/credit-limit`, { method: "PATCH", body: JSON.stringify(input) }, token);
}
export async function getCustomerCreditLimitHistory(token: string, customerId: string) {
  return apiRequest<{ history: CreditLimitHistoryEntry[] }>(`${customerPath(customerId)}/credit-limit-history`, {}, token);
}
export async function getBranchCommercial(token: string, customerId: string, branchId: string) {
  return apiRequest<BranchCommercialResponse>(branchPath(customerId, branchId), {}, token);
}
export async function setBranchPaymentTerms(token: string, customerId: string, branchId: string, input: { payment_terms_mode: "inherit_parent" | "independent"; payment_term_option_id?: string | null; custom_payment_terms?: string | null; reason: string }) {
  return apiRequest<{ commercial_configuration: CommercialConfiguration & { changed: boolean; retained_independent_terms: BranchCommercialResponse["payment_terms"]["retained_independent"] } }>(`${branchPath(customerId, branchId)}/payment-terms`, { method: "PATCH", body: JSON.stringify(input) }, token);
}
export async function setBranchCreditLimit(token: string, customerId: string, branchId: string, input: { credit_limit_mode: "inherit_parent" | "independent"; credit_limit_amount?: number | null; reason: string }) {
  return apiRequest<{ credit_limit: { branch_id: string; credit_limit_mode: "inherit_parent" | "independent"; credit_limit_amount: number | null; changed: boolean } }>(`${branchPath(customerId, branchId)}/credit-limit`, { method: "PATCH", body: JSON.stringify(input) }, token);
}
export async function getBranchCreditLimitHistory(token: string, customerId: string, branchId: string) {
  return apiRequest<{ history: CreditLimitHistoryEntry[] }>(`${branchPath(customerId, branchId)}/credit-limit-history`, {}, token);
}
export async function getBranchCommercialHistory(token: string, customerId: string, branchId: string) {
  return apiRequest<{ history: BranchCommercialHistoryEntry[] }>(`${branchPath(customerId, branchId)}/configuration-history`, {}, token);
}
