export type NoteActor = { id?: string; display_name?: string | null; role?: string | null; email?: string | null } | null;
export type InternalNote = {
  id: string; content: string; created_by?: string | null; created_at: string; updated_at: string;
  author?: NoteActor; updated_by_admin?: NoteActor; deleted_by_admin?: NoteActor;
  deleted_at?: string | null; deleted_by?: string | null;
};
export type NotesResponse = { notes: InternalNote[]; pagination?: { page: number; page_size: number; total: number; total_pages: number } };
export type NoteResponse = { note: InternalNote };
export type ActivityActor = { id?: string; display_name?: string | null; role?: string | null } | null;
export type CustomerActivity = {
  id: string; activity_type?: string; action?: string; description?: string | null;
  metadata?: Record<string, unknown> | null; entity_type?: string | null; entity_id?: string | null;
  occurred_at?: string; created_at?: string; actor?: ActivityActor;
  [key: string]: unknown;
};
export type ActivityResponse = { activities?: CustomerActivity[]; activity?: CustomerActivity[]; timeline?: CustomerActivity[]; pagination?: { page: number; page_size: number; total: number; total_pages: number } };
