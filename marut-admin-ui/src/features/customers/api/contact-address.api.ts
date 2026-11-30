import { apiRequest } from "../../../services/api/client";
import type { AddressInput, ContactInput, CustomerAddress, CustomerContact } from "../types/contact-address.types";

type Collection = "contacts" | "addresses";
type RecordType<C extends Collection> = C extends "contacts" ? CustomerContact : CustomerAddress;
type InputType<C extends Collection> = C extends "contacts" ? ContactInput : AddressInput;

function collectionPath(customerId: string, collection: Collection, branchId?: string) {
  const customerPath = `/customers/${encodeURIComponent(customerId)}`;
  const ownerPath = branchId ? `${customerPath}/branches/${encodeURIComponent(branchId)}` : customerPath;
  return `${ownerPath}/${collection}`;
}

export function listContactAddressRecords(token: string, customerId: string, collection: "contacts", branchId?: string, includeDeleted?: boolean): Promise<{ contacts: CustomerContact[] }>;
export function listContactAddressRecords(token: string, customerId: string, collection: "addresses", branchId?: string, includeDeleted?: boolean): Promise<{ addresses: CustomerAddress[] }>;
export function listContactAddressRecords(token: string, customerId: string, collection: Collection, branchId?: string, includeDeleted = false): Promise<{ contacts: CustomerContact[] } | { addresses: CustomerAddress[] }> {
  const query = includeDeleted ? "?include_deleted=true" : "";
  return apiRequest(`${collectionPath(customerId, collection, branchId)}${query}`, {}, token);
}

export async function createContactAddressRecord<C extends Collection>(token: string, customerId: string, collection: C, input: InputType<C>, branchId?: string): Promise<RecordType<C>> {
  const response = await apiRequest<{ contact?: CustomerContact; address?: CustomerAddress }>(collectionPath(customerId, collection, branchId), { method: "POST", body: JSON.stringify(input) }, token);
  return (collection === "contacts" ? response.contact : response.address) as RecordType<C>;
}

export async function updateContactAddressRecord<C extends Collection>(token: string, customerId: string, collection: C, recordId: string, input: Partial<InputType<C>>, branchId?: string): Promise<RecordType<C>> {
  const response = await apiRequest<{ contact?: CustomerContact; address?: CustomerAddress }>(`${collectionPath(customerId, collection, branchId)}/${encodeURIComponent(recordId)}`, { method: "PATCH", body: JSON.stringify(input) }, token);
  return (collection === "contacts" ? response.contact : response.address) as RecordType<C>;
}

export async function deleteContactAddressRecord<C extends Collection>(token: string, customerId: string, collection: C, recordId: string, branchId?: string): Promise<RecordType<C>> {
  const response = await apiRequest<{ contact?: CustomerContact; address?: CustomerAddress }>(`${collectionPath(customerId, collection, branchId)}/${encodeURIComponent(recordId)}`, { method: "DELETE" }, token);
  return (collection === "contacts" ? response.contact : response.address) as RecordType<C>;
}

export async function restoreContactAddressRecord<C extends Collection>(token: string, customerId: string, collection: C, recordId: string, branchId?: string): Promise<RecordType<C>> {
  const response = await apiRequest<{ contact?: CustomerContact; address?: CustomerAddress }>(`${collectionPath(customerId, collection, branchId)}/${encodeURIComponent(recordId)}/restore`, { method: "POST" }, token);
  return (collection === "contacts" ? response.contact : response.address) as RecordType<C>;
}
