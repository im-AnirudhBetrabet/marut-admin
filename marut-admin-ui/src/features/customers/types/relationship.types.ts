export type RelationshipType = {
  id: string;
  name: string;
  relationship_code: string;
  is_directional: boolean;
  is_active: boolean;
  created_at?: string;
  updated_at?: string;
};

export type RelatedCustomer = {
  id: string;
  customer_code: string;
  customer_type: "individual" | "business" | string;
  first_name: string | null;
  middle_name: string | null;
  last_name: string | null;
  business_name: string | null;
  status: "active" | "inactive" | "archived" | string;
  display_name: string | null;
  label: string;
};

export type CustomerRelationship = {
  id: string;
  relationship_type_id: string;
  customer_id_1: string;
  customer_id_2: string;
  created_at: string;
  created_by: string | null;
  deleted_at: string | null;
  deleted_by: string | null;
  related_customer: RelatedCustomer | null;
  relationship_type: Pick<RelationshipType, "id" | "name" | "relationship_code" | "is_directional" | "is_active"> | null;
  current_customer_role: "parent" | "subsidiary" | null;
};

export type RelationshipTypesResponse = { relationship_types: RelationshipType[] };
export type CustomerRelationshipsResponse = { customer_id: string; relationships: CustomerRelationship[] };
export type RelationshipMutationResponse = { relationship: unknown };
