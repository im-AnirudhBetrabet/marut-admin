import { apiRequest } from "../../../services/api/client";
import type {
  ClassificationsResponse,
  Customer,
  CustomerCreateInput,
  CustomerListParams,
  CustomerListResponse,
  CustomerLifecycleInput,
  CustomerLifecycleResponse,
  CustomerResponse,
  CustomerUpdateInput,
} from "../types/customer.types";

export function getCustomers(accessToken: string, params: CustomerListParams) {
    const query = new URLSearchParams();
    if (params.search) {
        query.set("search", params.search);
    }
    if (params.type) {
        query.set("type", params.type);
    }
    if (params.status) {
        query.set("status", params.status);
    }
    if (params.classification_id) {
        query.set("classification_id", params.classification_id);
    }
    query.set("page", String(params.page));
    query.set("page_size", String(params.page_size));
    return apiRequest<CustomerListResponse>(`/customers?${query.toString()}`, {}, accessToken);
}

export function getCustomerClassifications(accessToken: string, includeInactive = false) {
  const query = includeInactive ? "?include_inactive=true" : "";
  return apiRequest<ClassificationsResponse>(`/customers/classifications${query}`, {}, accessToken);
}

export async function getCustomer(accessToken: string, customerId: string): Promise<Customer> {
  const response = await apiRequest<CustomerResponse>(`/customers/${encodeURIComponent(customerId)}`, {}, accessToken);
  return response.customer;
}

export async function createCustomer(accessToken: string, input: CustomerCreateInput): Promise<Customer> {
  const response = await apiRequest<CustomerResponse>("/customers", {
    method: "POST",
    body: JSON.stringify(input),
  }, accessToken);
  return response.customer;
}

export async function updateCustomer(accessToken: string, customerId: string, input: CustomerUpdateInput): Promise<Customer> {
  const response = await apiRequest<CustomerResponse>(`/customers/${encodeURIComponent(customerId)}`, {
    method: "PATCH",
    body: JSON.stringify(input),
  }, accessToken);
  return response.customer;
}

export async function updateCustomerLifecycle(accessToken: string, customerId: string, input: CustomerLifecycleInput): Promise<Customer> {
  const response = await apiRequest<CustomerLifecycleResponse>(`/customers/${encodeURIComponent(customerId)}/lifecycle`, {
    method: "PATCH",
    body: JSON.stringify(input),
  }, accessToken);
  return response.customer;
}
