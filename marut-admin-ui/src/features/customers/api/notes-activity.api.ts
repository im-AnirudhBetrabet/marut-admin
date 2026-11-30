import { apiRequest } from "../../../services/api/client";
import type { ActivityResponse, NoteResponse, NotesResponse } from "../types/notes-activity.types";

type PageParams = { page?: number; page_size?: number; include_deleted?: boolean };
function query(params: PageParams) {
  const search = new URLSearchParams();
  search.set("page", String(params.page ?? 1));
  search.set("page_size", String(params.page_size ?? 25));
  if (params.include_deleted) search.set("include_deleted", "true");
  return `?${search.toString()}`;
}
const base = (customerId: string, branchId?: string) =>
  `/customers/${encodeURIComponent(customerId)}${branchId ? `/branches/${encodeURIComponent(branchId)}` : ""}`;

export function getInternalNotes(token: string, customerId: string, branchId?: string, params: PageParams = {}) {
  return apiRequest<NotesResponse>(`${base(customerId, branchId)}/notes${query(params)}`, {}, token);
}
export function createInternalNote(token: string, customerId: string, content: string, branchId?: string) {
  return apiRequest<NoteResponse>(`${base(customerId, branchId)}/notes`, { method: "POST", body: JSON.stringify({ content }) }, token);
}
export function updateInternalNote(token: string, customerId: string, noteId: string, content: string, branchId?: string) {
  return apiRequest<NoteResponse>(`${base(customerId, branchId)}/notes/${encodeURIComponent(noteId)}`, { method: "PATCH", body: JSON.stringify({ content }) }, token);
}
export function deleteInternalNote(token: string, customerId: string, noteId: string, branchId?: string) {
  return apiRequest<NoteResponse>(`${base(customerId, branchId)}/notes/${encodeURIComponent(noteId)}`, { method: "DELETE" }, token);
}
export function getCustomerActivity(token: string, customerId: string, branchId?: string, params: PageParams & { activity_type?: string } = {}) {
  const search = new URLSearchParams();
  search.set("page", String(params.page ?? 1)); search.set("page_size", String(params.page_size ?? 25));
  if (params.activity_type) search.set("activity_type", params.activity_type);
  const path = branchId ? `${base(customerId, branchId)}/activity` : `${base(customerId)}/activity`;
  return apiRequest<ActivityResponse>(`${path}?${search.toString()}`, {}, token);
}
