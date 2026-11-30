import { apiRequest } from "../../../services/api/client";
import type { CustomerRelationshipsResponse, RelationshipMutationResponse, RelationshipTypesResponse } from "../types/relationship.types";

export function getRelationshipTypes(accessToken: string) {
  return apiRequest<RelationshipTypesResponse>("/customers/relationship-types", {}, accessToken);
}

export function getCustomerRelationships(accessToken: string, customerId: string, includeDeleted = false) {
  const query = includeDeleted ? "?include_deleted=true" : "";
  return apiRequest<CustomerRelationshipsResponse>(`/customers/${encodeURIComponent(customerId)}/relationships${query}`, {}, accessToken);
}

export function createCustomerRelationship(
  accessToken: string,
  customerId: string,
  input: { related_customer_id: string; relationship_type_id: string; current_customer_role?: "parent" | "subsidiary" },
) {
  return apiRequest<RelationshipMutationResponse>(`/customers/${encodeURIComponent(customerId)}/relationships`, {
    method: "POST", body: JSON.stringify(input),
  }, accessToken);
}

export function deleteCustomerRelationship(accessToken: string, customerId: string, relationshipId: string) {
  return apiRequest<RelationshipMutationResponse>(`/customers/${encodeURIComponent(customerId)}/relationships/${encodeURIComponent(relationshipId)}`, {
    method: "DELETE",
  }, accessToken);
}
