import type {NoteRow} from './model';
import {plainTextProjection, validateStructuredDocument} from './domain/document';

/**
 * Backend rows are untrusted. One row with a missing `data` object or title used to
 * throw inside render (`row.data.archived`) and take the whole module down. Drop rows
 * without an identity, repair the display fields of the rest, and de-duplicate ids
 * (pagination can return an item twice when notes change between pages).
 */
export function normalizeNoteRows(items: unknown, existing: NoteRow[] = []): NoteRow[] {
  const seen = new Set(existing.map(row => row.record_id));
  const result: NoteRow[] = [];
  for (const raw of Array.isArray(items) ? items : []) {
    if (!raw || typeof raw !== 'object') continue;
    const row = raw as Partial<NoteRow> & {data?: unknown};
    if (typeof row.record_id !== 'string' || !row.record_id || seen.has(row.record_id)) continue;
    seen.add(row.record_id);
    const data = row.data && typeof row.data === 'object' ? row.data as Partial<NoteRow['data']> : {};
    const title = typeof data.title === 'string' && data.title.trim() ? data.title : 'Untitled note';
    const stamp = (value: unknown) => typeof value === 'string' && value.length <= 40 ? value : undefined;
    result.push({
      record_id: row.record_id,
      revision: typeof row.revision === 'number' ? row.revision : 0,
      updated_at: stamp((row as {updated_at?: unknown}).updated_at),
      created_at: stamp((row as {created_at?: unknown}).created_at),
      data: {
        ...(data as NoteRow['data']),
        title,
        plainTextProjection: repairedProjection(data),
        archived: data.archived === true,
        pinned: data.pinned === true,
        favourite: data.favourite === true,
        tagIds: Array.isArray(data.tagIds) ? data.tagIds : [],
      },
    });
  }
  return result;
}

/**
 * A stored projection that is really a serialized document. Some older records were
 * saved with `plainTextProjection` set to the raw document JSON instead of the text
 * extracted from its blocks, so the list showed `{"blocks": [...]}` as the preview.
 * Re-derive the text from the note's own blocks; anything else passes through
 * untouched. Saving the note again recomputes the stored projection correctly
 * (`finish()` in model.ts), so a repaired row also heals on next edit.
 */
function repairedProjection(data: Partial<NoteRow['data']>): string {
  const stored = typeof data.plainTextProjection === 'string' ? data.plainTextProjection : '';
  if (!looksLikeSerializedDocument(stored)) return stored;
  const validated = validateStructuredDocument(data.document);
  return validated.valid && validated.document ? plainTextProjection(validated.document) : '';
}

/**
 * A serialized document starts with `{` and carries a `blocks` array. The parse is
 * attempted first; a truncated serialization never parses, so the `"blocks"` key is
 * the fallback tell. A genuine note text starting with `{` and containing `"blocks"`
 * would be re-derived from its own document, which holds the same words.
 */
function looksLikeSerializedDocument(value: string): boolean {
  const trimmed = value.trim();
  if (!trimmed.startsWith('{')) return false;
  try {
    const parsed: unknown = JSON.parse(trimmed);
    return !!parsed && typeof parsed === 'object' && Array.isArray((parsed as {blocks?: unknown}).blocks);
  } catch {
    return trimmed.includes('"blocks"');
  }
}
