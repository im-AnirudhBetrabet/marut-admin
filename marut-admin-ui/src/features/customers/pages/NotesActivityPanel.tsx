import { useCallback, useEffect, useState, type FormEvent } from "react";
import { Activity, ChevronLeft, ChevronRight, Clock3, MessageSquare, Pencil, Plus, RefreshCw, Save, Trash2, X } from "lucide-react";
import { ApiError } from "../../../services/api/client";
import { useAuth } from "../../../app/useAuth";
import { hasModulePermission } from "../../../app/permissions/permissions";
import { createInternalNote, deleteInternalNote, getCustomerActivity, getInternalNotes, updateInternalNote } from "../api/notes-activity.api";
import type { CustomerActivity, InternalNote } from "../types/notes-activity.types";

type Props = { customerId: string; token: string; branchId?: string; ownerStatus: string; ownerName: string };
const PAGE_SIZE = 25;
const dateTime = (value?: string) => value ? new Intl.DateTimeFormat("en-IN", { dateStyle: "medium", timeStyle: "short" }).format(new Date(value)) : "—";
const actorName = (actor: { display_name?: string | null; role?: string | null } | null | undefined) => actor?.display_name || "Administrator";

export function NotesActivityPanel({ customerId, token, branchId, ownerStatus, ownerName }: Props) {
    const { admin } = useAuth();
    const isOwner = admin?.role === "owner";
    const canManage = hasModulePermission(admin, "customers", "manage");
    const [tab, setTab] = useState < "notes" | "activity" > ("notes");
    const [notes, setNotes] = useState < InternalNote[] > ([]);
    const [activities, setActivities] = useState < CustomerActivity[] > ([]);
    const [page, setPage] = useState(1);
    const [totalPages, setTotalPages] = useState(1);
    const [loading, setLoading] = useState(false);
    const [error, setError] = useState("");
    const [refresh, setRefresh] = useState(0);
    const [includeDeleted, setIncludeDeleted] = useState(false);
    const [content, setContent] = useState("");
    const [editing, setEditing] = useState < InternalNote | null > (null);
    const [saving, setSaving] = useState(false);
    const [deleting, setDeleting] = useState < string | null > (null);
    const archived = ownerStatus === "archived";

    const load = useCallback(async () => {
        setLoading(true); setError("");
        try {
            if (tab === "notes") {
                const result = await getInternalNotes(token, customerId, branchId, { page, page_size: PAGE_SIZE, include_deleted: isOwner && includeDeleted });
                setNotes(result.notes ?? []); setTotalPages(result.pagination?.total_pages ?? 1);
            } else {
                const result = await getCustomerActivity(token, customerId, branchId, { page, page_size: PAGE_SIZE });
                const items = result.activities ?? result.activity ?? result.timeline ?? [];
                setActivities(items); setTotalPages(result.pagination?.total_pages ?? 1);
            }
        } catch (cause) { setError(cause instanceof ApiError ? cause.message : cause instanceof Error ? cause.message : "Unable to load notes and activity."); }
        finally { setLoading(false); }
    }, [token, customerId, branchId, tab, page, includeDeleted, isOwner, refresh]);

    useEffect(() => { void load(); }, [load]);
    useEffect(() => { setPage(1); setIncludeDeleted(false); setEditing(null); setContent(""); }, [customerId, branchId, tab]);

    const canEdit = (note: InternalNote) => isOwner || note.author?.id === admin?.user.id || note.created_by === admin?.user.id;
    async function saveNote(event: FormEvent) {
        event.preventDefault();
        const trimmed = content.trim();
        if (!trimmed || saving || archived || !canManage) return;
        setSaving(true); setError("");
        try {
            if (editing) await updateInternalNote(token, customerId, editing.id, trimmed, branchId);
            else await createInternalNote(token, customerId, trimmed, branchId);
            setContent(""); setEditing(null); setRefresh(v => v + 1);
        } catch (cause) { setError(cause instanceof Error ? cause.message : "Unable to save note."); }
        finally { setSaving(false); }
    }
    async function removeNote(note: InternalNote) {
        if (!isOwner || deleting || !window.confirm("Soft-delete this internal note?")) return;
        setDeleting(note.id); setError("");
        try { await deleteInternalNote(token, customerId, note.id, branchId); setRefresh(v => v + 1); }
        catch (cause) { setError(cause instanceof Error ? cause.message : "Unable to delete note."); }
        finally { setDeleting(null); }
    }
    const activityItems = activities;

    return <section className="customers-detail-panel notes-activity-panel">
        <div className="customers-detail-panel-heading"><div><h2>Internal notes & activity</h2><p>Private operational notes and a record of customer activity for {ownerName}.</p></div><button type="button" className="customers-secondary-button" onClick={() => setRefresh(v => v + 1)} disabled={loading}><RefreshCw size={14} /> Refresh</button></div>
        <div className="notes-activity-tabs" role="tablist" aria-label="Notes and activity">
            <button type="button" role="tab" aria-selected={tab === "notes"} className={tab === "notes" ? "is-active" : ""} onClick={() => setTab("notes")}><MessageSquare size={14} /> Internal notes</button>
            <button type="button" role="tab" aria-selected={tab === "activity"} className={tab === "activity" ? "is-active" : ""} onClick={() => setTab("activity")}><Activity size={14} /> Activity timeline</button>
        </div>
        {error && <p className="customers-inline-error" role="alert">{error}</p>}
        {tab === "notes" ? <>
            {isOwner && <label className="notes-deleted-toggle"><input type="checkbox" checked={includeDeleted} onChange={e => { setIncludeDeleted(e.target.checked); setPage(1); }} /> Include deleted notes</label>}
            {canManage && !archived && <form className="notes-composer" onSubmit={saveNote}>
                <label className="customers-field"><span>{editing ? "Edit internal note" : "Add an internal note"} <b>*</b></span><textarea value={content} onChange={e => setContent(e.target.value)} rows={4} maxLength={10000} placeholder="Add context for colleagues. This note is internal and not shared with customers." required /></label>
                <div className="notes-composer-footer"><span>{content.length.toLocaleString("en-IN")} / 10,000</span><div>{editing && <button type="button" className="customers-secondary-button" onClick={() => { setEditing(null); setContent(""); }} disabled={saving}>Cancel</button>}<button type="submit" className="customers-primary-button" disabled={saving || !content.trim()}>{saving ? "Saving…" : editing ? <><Save size={14} /> Save note</> : <><Plus size={14} /> Add note</>}</button></div></div>
            </form>}
            {archived && <p className="customers-readonly-note">Archived customers and branches are read-only.</p>}
            {loading ? <div className="notes-empty"><RefreshCw size={16} /> Loading notes…</div> : notes.length === 0 ? <div className="notes-empty"><MessageSquare size={20} /><strong>No internal notes yet</strong><span>Notes added here are visible to authorized MARUT administrators only.</span></div> : <div className="internal-notes-list">{notes.map(note => <article className={`internal-note ${note.deleted_at ? "is-deleted" : ""}`} key={note.id}>
                <div className="internal-note-top"><div><strong>{actorName(note.author)}</strong><span>{dateTime(note.created_at)}{note.updated_at !== note.created_at ? " · Edited" : ""}{note.deleted_at ? " · Deleted" : ""}</span></div><div className="internal-note-actions">{!note.deleted_at && canEdit(note) && !archived && <button type="button" className="customers-icon-button" title="Edit note" onClick={() => { setEditing(note); setContent(note.content); }}><Pencil size={14} /></button>}{!note.deleted_at && isOwner && <button type="button" className="customers-icon-button customers-icon-button--danger" title="Delete note" onClick={() => void removeNote(note)} disabled={deleting === note.id}><Trash2 size={14} /></button>}</div></div>
                <p>{note.content}</p>{note.deleted_at && <small>Deleted {dateTime(note.deleted_at)}{note.deleted_by_admin ? ` by ${actorName(note.deleted_by_admin)}` : ""}</small>}
            </article>)}</div>}
        </> : <>
            {loading ? <div className="notes-empty"><RefreshCw size={16} /> Loading activity…</div> : activityItems.length === 0 ? <div className="notes-empty"><Activity size={20} /><strong>No activity to display</strong><span>Customer and branch note events will appear here.</span></div> : <div className="activity-timeline">{activityItems.map(item => <article className="activity-timeline-item" key={item.id}><span className="activity-timeline-marker"><Clock3 size={13} /></span><div><div className="activity-timeline-meta"><strong>{actorName(item.actor)}</strong><time>{dateTime(item.occurred_at ?? item.created_at)}</time></div><p>{item.description || item.action || item.activity_type || "Customer activity"}</p></div></article>)}</div>}
        </>}
        {!loading && totalPages > 1 && <div className="customers-pagination"><span>Page {page} of {totalPages}</span><div><button type="button" className="customers-secondary-button" onClick={() => setPage(p => Math.max(1, p - 1))} disabled={page <= 1}><ChevronLeft size={14} /> Previous</button><button type="button" className="customers-secondary-button" onClick={() => setPage(p => Math.min(totalPages, p + 1))} disabled={page >= totalPages}>Next <ChevronRight size={14} /></button></div></div>}
    </section>;
}
