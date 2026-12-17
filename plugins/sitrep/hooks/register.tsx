import { atom, read, update } from 'claude-code'
import type { Elements, Hook, Register } from 'claude-code'

import type { BgTask, Thumb } from '../types'

// Pi's look (repos/Pi/extensions/status-icons.ts, core-rules.ts, tool-rows-lib.ts),
// ported to Claude Code: colored status marks, the sitrep rule, quiet transcript chrome.

type Mark = { icon: string; color: 'success' | 'warning' | 'error' | 'suggestion' | 'merged' }

// Status mark -> Nerd Font Material Design glyph, same codepoints as Pi.
const MARKS: Record<string, Mark> = {
  '✔': { icon: '\u{f05e1}', color: 'success' }, // ✔ check_circle_outline
  'ℹ': { icon: '\u{f02fd}', color: 'warning' }, // ℹ information_outline
  '✘': { icon: '\u{f015a}', color: 'error' }, // ✘ close_circle_outline
  '➜': { icon: '\u{f0057}', color: 'suggestion' }, // ➜ arrow_right_circle_outline
  '⚑': { icon: '\u{f0211}', color: 'merged' }, // ⚑ flag_checkered: all done, nothing left for the agent
}

// A mark that opens a line, optionally after indentation and a list bullet.
const MARK_LINE = /^(\s*)(?:[-*]\s+)?([✔ℹ✘➜⚑])️?\s*(.*)$/
const FENCE = /^\s*(```|~~~)/

const ICONS = {
  read: '\u{f0b63}', // book_open_outline (cyan)
  edit: '\u{f0cb6}', // pencil_outline (yellow)
  bash: '\u{f140c}', // lightning_bolt_outline (magenta)
  skill: '\u{f0336}', // lightbulb (magenta)
  tool: '\u{f01a7}', // cube_outline (magenta)
  message: '\u{f0369}', // message_outline
  clock: '\u{f0954}', // clock_outline
}

/** Transcript geometry for terminal width `W`, in cells: Pi's `layout()` (tool-rows-lib.ts). */
export type Layout = { gutter: number; start: number; center: number; right: number }

export const ICON_COL = 3
const CENTER = 75
const GUTTER_GAP = 4

/**
 * Gutter (time, duration) and right column (file touched) drop out when narrow; the icon+center
 * block is centered on the page, shifted only as far as it takes to clear both.
 */
export function layout(W: number): Layout {
  const gutter = W >= 95 ? 14 : 0
  const right = W >= 130 ? 36 : 0
  const minStart = gutter ? gutter + GUTTER_GAP : 0
  const center = Math.max(1, Math.min(CENTER, W - minStart - right - ICON_COL - (right ? 1 : 0)))
  const block = ICON_COL + center
  const start = Math.max(minStart, Math.min(Math.floor((W - block) / 2), W - right - block - (right ? 1 : 0)))
  return { gutter, start, center, right }
}

type Segment =
  | { kind: 'plain'; text: string; gap: boolean }
  | { kind: 'table'; text: string; table: Table; gap: boolean }
  | { kind: 'mark'; mark: Mark; indent: number; head: string; rest: string; gap: boolean }

/** Split a reply into runs of plain markdown and mark lines (each with its continuation lines). */
export function segment(text: string): Segment[] {
  const out: Segment[] = []
  let inFence = false
  let gap = false
  let plain: string[] = []
  let plainGap = false
  let cur: Extract<Segment, { kind: 'mark' }> | null = null
  const flushPlain = () => {
    while (plain.length && plain[plain.length - 1]?.trim() === '') plain.pop()
    splitTables(plain).forEach((s, i) => out.push({ ...s, gap: i === 0 ? plainGap : s.gap }))
    plain = []
  }
  for (const line of text.split('\n')) {
    if (FENCE.test(line)) inFence = !inFence
    const m = inFence ? null : MARK_LINE.exec(line)
    if (m) {
      flushPlain()
      const seg: Extract<Segment, { kind: 'mark' }> = {
        kind: 'mark', mark: MARKS[m[2] ?? ''] ?? MARKS['\u2139']!, indent: m[1]?.length ?? 0, head: m[3] ?? '', rest: '', gap,
      }
      cur = seg
      out.push(seg)
      gap = false
    } else if (!inFence && line.trim() === '') {
      cur = null
      if (plain.length) plain.push('')
      gap = true
    } else if (cur && !TABLE_ROW.test(line)) {
      cur.rest += (cur.rest ? '\n' : '') + line.replace(/^ {0,2}/, '')
    } else {
      cur = null
      if (!plain.length) plainGap = gap
      plain.push(line)
      gap = false
    }
  }
  flushPlain()
  return out
}

/** A GFM table: header cells, alignment per column, body rows (cells as inline markdown). */
export type Table = { head: string[]; align: ('left' | 'center' | 'right')[]; rows: string[][] }

const TABLE_ROW = /^\s*\|.*\|\s*$/
const TABLE_RULE = /^\s*\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)*\|?\s*$/

/** A table row's cells; `\|` stays a literal bar. */
function cells(line: string): string[] {
  const t = line.trim().replace(/^\|/, '').replace(/\|$/, '')
  return t.split(/(?<!\\)\|/).map(c => c.trim().replace(/\\\|/g, '|'))
}

/** Split plain lines into runs of markdown and GFM tables (header, rule, rows), skipping fences. */
export function splitTables(lines: string[]): Segment[] {
  const out: Segment[] = []
  let text: string[] = []
  let textGap = false
  let gap = false // a blank line since the last segment or text line
  let inFence = false
  const flush = () => {
    while (text.length && text[text.length - 1]?.trim() === '') { text.pop(); gap = true }
    if (text.length) out.push({ kind: 'plain', text: text.join('\n'), gap: textGap })
    text = []
  }
  for (let i = 0; i < lines.length; i++) {
    const line = lines[i] ?? ''
    if (FENCE.test(line)) inFence = !inFence
    const rule = lines[i + 1]
    if (!inFence && line.includes('|') && rule !== undefined && TABLE_RULE.test(rule) && rule.includes('-')) {
      flush()
      const head = cells(line)
      const align = cells(rule).map(c => (c.startsWith(':') && c.endsWith(':') ? 'center' : c.endsWith(':') ? 'right' : 'left') as Table['align'][number])
      const body = [line, rule]
      const rows: string[][] = []
      let j = i + 2
      for (; j < lines.length && (lines[j] ?? '').includes('|') && (lines[j] ?? '').trim() !== ''; j++) {
        body.push(lines[j] ?? '')
        rows.push(cells(lines[j] ?? ''))
      }
      out.push({ kind: 'table', text: body.join('\n'), table: { head, align, rows }, gap })
      gap = false
      i = j - 1
      continue
    }
    if (!text.length) {
      if (line.trim() === '') { gap = true; continue }
      textGap = gap
      gap = false
    }
    text.push(line)
  }
  flush()
  return out
}

/** Inline markdown reduced to the text it shows: code, bold, italics, strikes and links unwrapped. */
export function plainInline(md: string): string {
  return md
    .replace(/<br\s*\/?>/gi, ' ')
    .replace(/`([^`]*)`/g, '$1')
    .replace(/!?\[([^\]]*)\]\(([^)]*)\)/g, '$1')
    .replace(/(\*\*|__)(.+?)\1/g, '$2')
    .replace(/~~(.+?)~~/g, '$1')
    .replace(/(^|[\s(])[*_](\S(?:.*?\S)?)[*_](?=$|[\s).,;:!?])/g, '$1$2')
    .replace(/\\([\\`*_{}\[\]()#+\-.!|])/g, '$1')
}

/** Terminal cells a string takes: wide East Asian and emoji count 2, combining marks 0. */
export function cellWidth(s: string): number {
  let w = 0
  for (const ch of s) {
    const c = ch.codePointAt(0) ?? 0
    if ((c >= 0x300 && c <= 0x36f) || (c >= 0xfe00 && c <= 0xfe0f) || c === 0x200d) continue
    w += (c >= 0x1100 && c <= 0x115f) || (c >= 0x2e80 && c <= 0xa4cf) || (c >= 0xac00 && c <= 0xd7a3)
      || (c >= 0xf900 && c <= 0xfaff) || (c >= 0xfe30 && c <= 0xfe4f) || (c >= 0xff00 && c <= 0xff60)
      || (c >= 0xffe0 && c <= 0xffe6) || (c >= 0x1f300 && c <= 0x1faff) || (c >= 0x20000 && c <= 0x3fffd) ? 2 : 1
  }
  return w
}

/** Word-wrap `text` to `width` cells; a word longer than the width is broken. Always one line at least. */
export function wrapCell(text: string, width: number): string[] {
  const lines: string[] = []
  let line = ''
  const push = () => { lines.push(line); line = '' }
  for (const word of text.split(/\s+/).filter(Boolean)) {
    let w = word
    if (line && cellWidth(line) + 1 + cellWidth(w) <= width) { line += ' ' + w; continue }
    if (line) push()
    while (cellWidth(w) > width) {
      let cut = ''
      for (const ch of w) { if (cellWidth(cut + ch) > width) break; cut += ch }
      if (!cut) cut = [...w][0] ?? ''
      lines.push(cut)
      w = w.slice(cut.length)
    }
    line = w
  }
  if (line || !lines.length) push()
  return lines
}

/** Narrowest a column gets before the table gives up on a grid. */
const MIN_COL = 6
/** A column is not squeezed below its longest word, up to this many cells. */
const WORD_COL = 16

/**
 * Column widths that fit `avail` content cells. All natural widths when they fit; else each column
 * keeps its longest word (`words`, capped at WORD_COL), or failing that MIN_COL, and the room left
 * goes to the columns in proportion to what they still lack. Null when not even MIN_COL fits.
 */
export function columnWidths(natural: number[], words: number[], avail: number): number[] | null {
  const sum = (a: number[]) => a.reduce((x, y) => x + y, 0)
  if (sum(natural) <= avail) return natural
  let floor = natural.map((n, i) => Math.min(n, Math.max(MIN_COL, Math.min(WORD_COL, words[i] ?? 0))))
  if (sum(floor) > avail) floor = natural.map(n => Math.min(n, MIN_COL))
  if (sum(floor) > avail) return null
  const lack = natural.map((n, i) => n - (floor[i] ?? 0))
  const room = avail - sum(floor)
  const total = sum(lack)
  const widths = floor.map((f, i) => f + Math.floor((room * (lack[i] ?? 0)) / total))
  // Rounding leaves a few cells: give them to the columns that lack the most.
  const order = lack.map((_, i) => i).sort((x, y) => (lack[y] ?? 0) - (lack[x] ?? 0))
  for (let spare = avail - sum(widths), k = 0; spare > 0; spare--, k++) {
    const i = order[k % order.length] ?? 0
    widths[i] = (widths[i] ?? 0) + 1
  }
  return widths
}

/** A table drawn as box-drawing lines no wider than `width`; `head` marks the header lines. */
export type TableLine = { text: string; head: boolean }

/** Draw `t` to fit `width` cells, wrapping cells; null when its columns cannot fit (see tableCards). */
export function renderTable(t: Table, width: number): TableLine[] | null {
  const n = Math.max(t.head.length, ...t.rows.map(r => r.length))
  const grid = [t.head, ...t.rows].map(r => Array.from({ length: n }, (_, i) => plainInline(r[i] ?? '')))
  const natural = Array.from({ length: n }, (_, i) => Math.max(1, ...grid.map(r => cellWidth(r[i] ?? ''))))
  const words = Array.from({ length: n }, (_, i) =>
    Math.max(1, ...grid.flatMap(r => (r[i] ?? '').split(/\s+/).map(cellWidth))))
  const widths = columnWidths(natural, words, width - (3 * n + 1))
  if (!widths) return null
  const rule = (l: string, m: string, r: string) => l + widths.map(w => '─'.repeat(w + 2)).join(m) + r
  const pad = (s: string, w: number, a: Table['align'][number] | undefined) => {
    const room = w - cellWidth(s)
    const before = a === 'right' ? room : a === 'center' ? Math.floor(room / 2) : 0
    return ' '.repeat(before) + s + ' '.repeat(room - before)
  }
  const out: TableLine[] = [{ text: rule('┌', '┬', '┐'), head: false }]
  grid.forEach((row, r) => {
    const wrapped = row.map((c, i) => wrapCell(c, widths[i] ?? 1))
    const height = Math.max(...wrapped.map(w => w.length))
    for (let k = 0; k < height; k++) {
      const text = '│ ' + wrapped.map((w, i) => pad(w[k] ?? '', widths[i] ?? 1, r === 0 ? 'center' : t.align[i])).join(' │ ') + ' │'
      out.push({ text, head: r === 0 })
    }
    if (r < grid.length - 1) out.push({ text: rule('├', '┼', '┤'), head: false })
  })
  out.push({ text: rule('└', '┴', '┘'), head: false })
  return out
}

/** A table too wide for a grid, as markdown: one block per row, each cell under its bold header. */
export function tableCards(t: Table): string {
  return t.rows
    .map(row => t.head.map((h, i) => `- **${plainInline(h) || `Column ${i + 1}`}:** ${row[i] ?? ''}`).join('\n'))
    .join('\n\n')
}

/** Bold the line's lead fragment (up to the first `: `, `. ` or ` — `) when it is plain text. */
export function boldHead(line: string): string {
  const m = /^([^`*_\[\]]{3,70}?)(:|\.|\s—)(\s)/.exec(line)
  return m ? `**${m[1]}${m[2]}**${m[3]}${line.slice(m[0].length)}` : line
}

export function duration(ms: number): string {
  const s = Math.round(ms / 1000)
  if (s < 60) return `${s}s`
  const m = Math.floor(s / 60)
  if (m < 60) return `${m}m ${s % 60}s`
  return `${Math.floor(m / 60)}h ${m % 60}m`
}

type Style = { icon: string; color: string }

function style(tool: string): Style {
  if (['Read', 'NotebookRead', 'Grep', 'Glob', 'LSP', 'ToolSearch', 'WebFetch', 'WebSearch'].includes(tool))
    return { icon: ICONS.read, color: 'cyan' }
  if (['Edit', 'Write', 'NotebookEdit'].includes(tool)) return { icon: ICONS.edit, color: 'yellow' }
  if (tool === 'Bash' || tool === 'Monitor') return { icon: ICONS.bash, color: 'magenta' }
  if (tool === 'Skill') return { icon: ICONS.skill, color: 'magenta' }
  return { icon: ICONS.tool, color: 'magenta' }
}

/** A tool call as a row draws it: `ToolUse` props and `ToolGroupCall` share these. */
type Call = {
  tool_use_id?: string
  tool: string
  input: unknown
  isRunning: boolean
  isErrored: boolean
  isInterrupted: boolean
  output?: unknown
}

/** Start and duration of each call this session ran, keyed by tool_use_id. */
const timing = new Map<string, { startedAt: number; ms?: number }>()

const oneLine = (s: string) => s.replace(/\s+/g, ' ').trim()
const tilde = (p: string) => p.replace(/^\/home\/[^/]+/, '~')
const base = (p: string) => p.split('/').pop() ?? p
const plural = (n: number, one: string, many: string) => `${n} ${n === 1 ? one : many}`
const MAIN_ARG_KEYS = ['description', 'subject', 'question', 'query', 'prompt', 'url', 'command', 'path', 'skill', 'name', 'id']

/** Head of a row: the call's own description when it has one, else what identifies it (dim). */
export function head(tool: string, input: Record<string, unknown>): { text: string; isDim: boolean } {
  const str = (k: string) => (typeof input[k] === 'string' ? (input[k] as string) : '')
  if (str('description')) return { text: oneLine(str('description')), isDim: false }
  if (tool === 'Bash') return { text: oneLine(str('command')), isDim: true }
  if (tool === 'Grep' || tool === 'Glob')
    return { text: oneLine(`${str('pattern')}${str('path') ? ` in ${tilde(str('path'))}` : ''}`), isDim: true }
  const path = str('file_path') || str('notebook_path')
  if (path) return { text: tilde(path), isDim: true }
  const key = MAIN_ARG_KEYS.find(k => str(k)) ?? Object.keys(input).find(k => typeof input[k] === 'string')
  return { text: oneLine(`${tool} ${key ? str(key) : ''}`), isDim: true }
}

/** Gutter duration, at most 4 cells: "3s", "59s", "1m04", "12m", "2h05", "14h". */
export function formatDuration(ms: number): string {
  const s = Math.floor(ms / 1000)
  if (s < 60) return `${s}s`
  const m = Math.floor(s / 60)
  if (m < 10) return `${m}m${String(s % 60).padStart(2, '0')}`
  if (m < 60) return `${m}m`
  const hours = Math.floor(m / 60)
  return hours < 10 ? `${hours}h${String(m % 60).padStart(2, '0')}` : `${hours}h`
}

/** The 14-cell gutter: `HH:MM:SS  dur`, blank where unknown. */
export function gutterText(startedAt?: number, ms?: number): string {
  const d = startedAt === undefined ? undefined : new Date(startedAt)
  const time = d ? [d.getHours(), d.getMinutes(), d.getSeconds()].map(n => String(n).padStart(2, '0')).join(':') : ''
  return `${time.padEnd(8)}  ${ms === undefined ? '' : formatDuration(ms).padStart(4)}`
}

type Part = { text: string; color?: string; isDim?: boolean }

const lineCount = (t: string) => (t ? t.replace(/\n$/, '').split('\n').length : 0)

function textOf(output: unknown): string {
  if (typeof output === 'string') return output
  const content = (output as { content?: unknown } | undefined)?.content
  if (!Array.isArray(content)) return ''
  return content.map(c => (c && typeof c === 'object' && 'text' in c ? String(c.text) : '')).join('\n')
}

/** +added/-removed of an Edit or Write patch. */
function diffCounts(output: unknown): { added: number; removed: number } | undefined {
  const hunks = (output as { structuredPatch?: { lines: string[] }[] } | undefined)?.structuredPatch
  if (!Array.isArray(hunks)) return undefined
  let added = 0
  let removed = 0
  for (const hunk of hunks)
    for (const l of hunk.lines) {
      if (l.startsWith('+')) added++
      else if (l.startsWith('-')) removed++
    }
  return { added, removed }
}

/** Right-aligned summary of a call, Pi's `summarize()` for Claude Code's tools. */
export function summarize(c: Call, ms: number | undefined, hasGutter: boolean): Part[] {
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  const o = c.output as Record<string, any> | undefined
  const took = hasGutter || ms === undefined ? [] : [{ text: duration(ms), isDim: true }]
  if (c.isRunning) return [{ text: '…', isDim: true }]
  if (c.isInterrupted) return [{ text: 'interrupted', color: 'red' }]
  if (c.isErrored) {
    const first = oneLine(textOf(c.output).split('\n').find(l => l.trim()) ?? '')
    return c.tool === 'Bash' || !first
      ? [{ text: 'error', color: 'red' }, ...(ms === undefined ? [] : [{ text: ` in ${duration(ms)}`, isDim: true }])]
      : [{ text: first.slice(0, 40), color: 'red' }]
  }
  switch (c.tool) {
    case 'Read':
      return typeof o?.file?.numLines === 'number' ? [{ text: plural(o.file.numLines, 'line', 'lines'), color: 'green' }] : []
    case 'Write':
    case 'Edit': {
      if (o?.type === 'create') return [{ text: plural(lineCount(o.content ?? ''), 'line', 'lines'), color: 'green' }]
      const d = diffCounts(o)
      return d
        ? [{ text: `+${d.added}`, color: 'green' }, { text: '/', isDim: true }, { text: `-${d.removed}`, color: 'red' }]
        : [{ text: 'applied', color: 'green' }]
    }
    case 'Bash':
      return took
    case 'Grep':
      if (typeof o?.numMatches === 'number')
        return [
          { text: plural(o.numMatches, 'match', 'matches'), color: 'green' },
          { text: ' in ', isDim: true },
          { text: plural(o.numFiles ?? 0, 'file', 'files'), color: 'cyan' },
        ]
      if (o?.mode === 'content' && typeof o?.numLines === 'number')
        return [{ text: plural(o.numLines, 'line', 'lines'), color: 'green' }]
      return typeof o?.numFiles === 'number' ? [{ text: plural(o.numFiles, 'file', 'files'), isDim: true }] : []
    case 'Glob':
      return typeof o?.numFiles === 'number' ? [{ text: plural(o.numFiles, 'file', 'files'), isDim: true }] : []
    default: {
      const n = lineCount(textOf(c.output))
      return n ? [{ text: plural(n, 'line', 'lines'), color: 'green' }] : took
    }
  }
}

type UI = Elements['terminal']

/** Cells the engine's own rows open with (`● `): kept left of the center column. */
const ENGINE_BULLET = 2

/** A dim one-line row of ours: icon in the icon column, text in the center column. */
function iconRow(ui: Pick<UI, 'Box' | 'Text'>, W: number | undefined, icon: string, text: string) {
  const { Box, Text } = ui
  const L = W ? layout(W) : undefined
  return (
    <Box marginLeft={L?.start ?? 0} width={L ? ICON_COL + L.center : undefined} flexDirection="row">
      <Box width={ICON_COL} flexShrink={0}>
        <Text dimColor>{icon}</Text>
      </Box>
      <Text dimColor wrap="truncate-end">
        {text}
      </Text>
    </Box>
  )
}

/** One Pi tool row: gutter, spinner while working, icon, head … summary, file touched. */
function toolRow(ui: UI, call: Call, L: Layout, key?: string, spin?: string) {
  const { Box, Text } = ui
  const t = call.tool_use_id ? timing.get(call.tool_use_id) : undefined
  const input = (call.input && typeof call.input === 'object' ? call.input : {}) as Record<string, unknown>
  const lead = head(call.tool, input)
  const st = style(call.tool)
  const summary = summarize(call, t?.ms, L.gutter > 0)
  const path = typeof input.file_path === 'string' ? input.file_path : ''
  const touched = (call.tool === 'Edit' || call.tool === 'Write') && path ? base(path) : ''
  return (
    <Box key={key} flexDirection="row">
      <Box width={L.start} flexShrink={0} flexDirection="row">
        <Box width={L.gutter} flexShrink={0}>
          {L.gutter ? <Text dimColor>{gutterText(t?.startedAt, t?.ms)}</Text> : null}
        </Box>
        {spin && L.start - L.gutter >= SPIN_COL ? (
          <Box marginLeft={L.start - L.gutter - SPIN_COL} width={SPIN_COL} flexShrink={0}>
            <Text color={st.color}>{spin}</Text>
          </Box>
        ) : null}
      </Box>
      <Box width={ICON_COL + L.center} flexShrink={0} flexDirection="row">
        <Box width={ICON_COL} flexShrink={0}>
          <Text color={st.color}>{st.icon}</Text>
        </Box>
        <Box flexGrow={1} flexShrink={1}>
          {/* A described step is a tad dimmer than reply text (the theme's inactive grey), so output stands out. */}
          <Text dimColor={lead.isDim} color={lead.isDim ? undefined : 'inactive'} wrap="truncate-end">
            {lead.text}
          </Text>
        </Box>
        {summary.length ? (
          <Box flexShrink={0} marginLeft={1}>
            <Text>
              {summary.map((p, i) => (
                <Text key={String(i)} color={p.color} dimColor={p.isDim}>
                  {p.text}
                </Text>
              ))}
            </Text>
          </Box>
        ) : null}
      </Box>
      {L.right && touched ? (
        <Box width={L.right} flexShrink={0} marginLeft={2}>
          <Text dimColor wrap="truncate-end">
            {touched}
          </Text>
        </Box>
      ) : null}
    </Box>
  )
}

// --- Image thumbnails: pasted images and image Reads, ROWS high, at most the center column wide.

/** Terminal rows a thumbnail takes: about 135px at a 17px cell. */
const THUMB_ROWS = 8
/** Rows of a thumbnail stored before `rows` was kept. */
const OLD_THUMB_ROWS = 3
/** A cell's height over its width, to keep the picture's proportions. */
const CELL_ASPECT = 2.1
/** Pixel height of the PNG made, at most: twice the shown size, for HiDPI; smaller pictures are not enlarged. */
const THUMB_PX = 270

const thumbs = atom({ plugin: 'sitrep', key: 'thumbnails' } as const, {})

type Api = Parameters<Hook<'ui.render'>>[0]
type ImageSource = { base64: string; label: string }

/** Keys being converted now, so a redraw does not start a second conversion. */
const pending = new Set<string>()

/** FNV-1a of a string, so a user message's text can key the cache. */
export function hash(text: string): string {
  let h = 0x811c9dc5
  for (let i = 0; i < text.length; i++) {
    h ^= text.charCodeAt(i)
    h = Math.imul(h, 0x01000193)
  }
  return (h >>> 0).toString(36)
}

/** Width and height from a base64 PNG's IHDR, or null when it is no PNG. */
export function pngSize(base64: string): { width: number; height: number } | null {
  const raw = atob(base64.slice(0, 44))
  const bytes = Uint8Array.from(raw, c => c.charCodeAt(0))
  if (bytes.length < 24 || bytes[1] !== 0x50) return null
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength)
  return { width: view.getUint32(16), height: view.getUint32(20) }
}

/**
 * Cells a thumbnail of `width` × `height` px takes: THUMB_ROWS high, or fewer rows when the center column
 * caps a wide picture's width, so its proportions hold.
 */
export function thumbSize(width: number, height: number): { columns: number; rows: number } {
  const columns = Math.max(1, Math.min(CENTER, Math.round((THUMB_ROWS * CELL_ASPECT * width) / height)))
  return { columns, rows: fitRows(columns, width, height, THUMB_ROWS) }
}

/** Rows that keep a `width` × `height` px picture's proportions at `columns` wide, 1 to `max`. */
function fitRows(columns: number, width: number, height: number, max: number): number {
  return Math.max(1, Math.min(max, Math.round((columns * height) / (width * CELL_ASPECT))))
}

/**
 * Half-block cells for a Raster from raw RGB pixels `columns` wide and `2 * rows` high:
 * `▀` with the upper pixel as foreground and the lower as background, so any truecolor terminal draws it.
 */
export function halfBlocks(rgb: Uint8Array, columns: number, rows: number): string {
  const words = new Uint32Array(columns * rows * 3)
  const px = (x: number, y: number) => {
    const i = (y * columns + x) * 3
    return ((rgb[i] ?? 0) << 16) | ((rgb[i + 1] ?? 0) << 8) | (rgb[i + 2] ?? 0)
  }
  for (let r = 0; r < rows; r++)
    for (let x = 0; x < columns; x++) {
      const w = (r * columns + x) * 3
      words[w] = 0x2580
      words[w + 1] = px(x, 2 * r)
      words[w + 2] = px(x, 2 * r + 1)
    }
  const bytes = new Uint8Array(words.buffer)
  let bin = ''
  for (let i = 0; i < bytes.length; i++) bin += String.fromCharCode(bytes[i] ?? 0)
  return btoa(bin)
}

/** Runs `script` under sh with `stdin`, answering its trimmed stdout, or '' when it failed. */
async function sh($: Api, script: string, stdin: string): Promise<string> {
  const { exitCode, stdout } = await $.process.run(['sh', '-c', script], { stdin, timeoutMs: 15_000 })
  return exitCode === 0 ? stdout.trim() : ''
}

/**
 * Shrinks each image (duplicates dropped) to a THUMB_PX-high PNG for the terminal's picture protocol, plus
 * half-block cells for terminals without one, with ImageMagick, and stores the result under `key`.
 */
async function makeThumbs($: Api, key: string, sources: ImageSource[]): Promise<void> {
  if (pending.has(key)) return
  pending.add(key)
  try {
    const made: Thumb[] = []
    const seen = new Set<string>()
    for (const source of sources) {
      if (seen.has(source.base64)) continue
      seen.add(source.base64)
      const png = await sh($, `base64 -d | magick - -thumbnail 'x${THUMB_PX}>' -unsharp 0x0.6 -strip png:- | base64 -w0`, source.base64)
      const size = png ? pngSize(png) : null
      if (!size) continue
      const { columns, rows } = thumbSize(size.width, size.height)
      const rgb = await sh($, `base64 -d | magick - -resize ${columns}x${rows * 2}! -depth 8 rgb:- | base64 -w0`, png)
      const cells = rgb ? halfBlocks(Uint8Array.from(atob(rgb), c => c.charCodeAt(0)), columns, rows) : ''
      made.push({ png, ...size, columns, rows, cells, label: source.label })
    }
    await update($, thumbs, all => ({ ...all, [key]: made.length ? made : null }))
  } catch {
    await update($, thumbs, all => ({ ...all, [key]: null }))
  } finally {
    pending.delete(key)
  }
}

/**
 * Whether the terminal draws pictures (kitty placeholders): Ghostty, kitty or WezTerm with no multiplexer
 * between, or anywhere CLAUDE_CODE_FORCE_TERMINAL_IMAGES is set (a multiplexer that passes
 * kitty graphics through). Elsewhere (tmux, Alacritty) an Image draws only its alt, so the half-block Raster is used.
 */
let drawsPictures: Promise<boolean> | undefined
function picturesDrawn($: Api): Promise<boolean> {
  drawsPictures ??= $.process
    .run(['sh', '-c', 'echo "$TERM_PROGRAM|$TERM|$TMUX|$ZELLIJ|$CLAUDE_CODE_FORCE_TERMINAL_IMAGES"'])
    .then(({ stdout }) => {
      const [program = '', term = '', tmux = '', zellij = '', forced = ''] = stdout.trim().split('|')
      if (forced && forced !== '0' && forced !== 'false') return true
      if (tmux || zellij) return false
      return /^(ghostty|kitty|WezTerm)$/i.test(program) || /kitty|ghostty/i.test(term)
    })
    .catch(() => false)
  return drawsPictures
}

/** The image a Read answered, when it read one. */
export function readImage(tool: string, input: unknown, output: unknown): ImageSource | null {
  const out = output as { type?: string; file?: { base64?: string } } | undefined
  if (tool !== 'Read' || out?.type !== 'image' || !out.file?.base64) return null
  const path = String((input as { file_path?: string } | undefined)?.file_path ?? 'image')
  return { base64: out.file.base64, label: base(path) }
}

/** The images of the newest stored user message whose text holds `text`; null when none is stored yet. */
async function pastedImages($: Api, text: string): Promise<ImageSource[] | null> {
  const messages = await $.session.messages({ as: 'api' })
  if ('deny' in messages) return null
  const needle = text.trim().slice(0, 200)
  const labels = [...text.matchAll(/\[Image #(\d+)\]/g)].map(m => `[Image #${m[1]}]`)
  for (let i = messages.length - 1; i >= 0; i--) {
    const m = messages[i]
    if (!m || m.role !== 'user') continue
    const said = m.content.filter(b => b.type === 'text').map(b => String(b.text)).join('\n')
    if (!said.includes(needle)) continue
    return m.content
      .filter(b => b.type === 'image' && (b.source as { type?: string } | undefined)?.type === 'base64')
      .map((b, n) => ({ base64: String((b.source as { data: string }).data), label: labels[n] ?? `[Image #${n + 1}]` }))
  }
  return null
}

/** The stored thumbnails of `key`, starting their conversion on first sight. */
async function thumbsFor($: Api, key: string, sources: () => Promise<ImageSource[] | null> | ImageSource[]): Promise<Thumb[]> {
  const known = (await read($, thumbs))[key]
  if (known === undefined && !pending.has(key)) {
    void Promise.resolve(sources())
      .then(async list => {
        // Not stored yet (a prompt draws before it lands): a later draw tries again.
        if (list === null) return
        if (!list.length) await update($, thumbs, all => ({ ...all, [key]: null }))
        else await makeThumbs($, key, list)
      })
      .catch(() => undefined)
  }
  return known ?? []
}

/** Thumbnails in the center column, each label vertically centered beside its picture. */
function thumbStrip(ui: Pick<UI, 'Box' | 'Text' | 'Image' | 'Raster'>, L: Layout, list: Thumb[], pictures: boolean) {
  const { Box, Text, Image, Raster } = ui
  return (
    <Box marginLeft={L.start + ICON_COL} width={L.center} flexDirection="row" flexWrap="wrap">
      {list.map((t, i) => (
        <Box key={`t${i}`} flexDirection="row" alignItems="center" marginRight={2}>
          {pictures || !t.cells ? (
            <Image
              source={{ png: t.png }}
              columns={Math.min(L.center, t.columns)}
              rows={fitRows(Math.min(L.center, t.columns), t.width, t.height, t.rows ?? OLD_THUMB_ROWS)}
              alt=" "
            />
          ) : (
            <Raster key={`r${i}`} cells={t.cells} columns={t.columns} rows={t.rows ?? OLD_THUMB_ROWS} />
          )}
          <Text dimColor>{` ${t.label}`}</Text>
        </Box>
      ))}
    </Box>
  )
}

// --- Draft thumbnails: the images pasted into the prompt box, shown above it before the prompt is sent.
// No API hands a plugin a draft's images, so a new `[Image #N]` chip is read off the clipboard it was pasted
// from (wl-paste, else xclip). Inside herdr the paste comes from the herdr client's clipboard, which herdr saves
// as a file per paste; the newest file from the last few seconds is used instead, never the local clipboard,
// which may hold another image. A dragged-in file is not on the clipboard and gets none.

const draft = atom({ plugin: 'sitrep', key: 'draft' } as const, [])

/** The `[Image #N]` chips in a draft, in order. */
export function imageLabels(text: string): string[] {
  return [...new Set([...text.matchAll(/\[Image #(\d+)\]/g)].map(m => `[Image #${m[1]}]`))]
}

const CLIPBOARD_IMAGE = [
  'if command -v wl-paste >/dev/null && t=$(wl-paste --list-types 2>/dev/null | grep -m1 "^image/"); then wl-paste -t "$t"',
  'else t=$(xclip -selection clipboard -t TARGETS -o 2>/dev/null | grep -m1 "^image/") && xclip -selection clipboard -t "$t" -o; fi',
].join('; ')

/** Inside herdr (HERDR_ENV=1): `herdr`, then each saved paste as `<mtime seconds> <path>`; outside, nothing. */
const HERDR_PASTES = `[ "$HERDR_ENV" = 1 ] || exit 0; echo herdr; d=/tmp/herdr-clipboard-images-$(id -u); [ -d "$d" ] && find "$d" -maxdepth 1 -type f -printf '%T@ %p\\n'; true`

/** How fresh a herdr paste must be to belong to a chip just noticed: the chip shows within moments of the paste. */
const HERDR_PASTE_SECONDS = 10

/** herdr paste files already shown for a chip. */
const usedPastes = new Set<string>()

/** The newest paste among `<mtime> <path>` lines from the last HERDR_PASTE_SECONDS before `now` not in `used`. */
export function freshPaste(lines: string[], now: number, used: ReadonlySet<string>): string | null {
  const recent = lines
    .map(l => ({ at: Number(l.slice(0, l.indexOf(' '))), path: l.slice(l.indexOf(' ') + 1) }))
    .filter(p => p.path && !used.has(p.path) && now - p.at >= 0 && now - p.at <= HERDR_PASTE_SECONDS)
    .sort((a, b) => b.at - a.at)
  return recent[0]?.path ?? null
}

/**
 * The image just pasted through herdr, base64: null outside herdr, '' inside it when no fresh paste file is found
 * (the local clipboard may hold another image, so the chip then gets no thumbnail rather than a wrong one).
 */
async function herdrPaste($: Api): Promise<string | null> {
  const [mark, ...lines] = (await sh($, HERDR_PASTES, '')).split('\n').filter(Boolean)
  if (mark !== 'herdr') return null
  const file = freshPaste(lines, Date.now() / 1000, usedPastes)
  if (!file) return ''
  usedPastes.add(file)
  return sh($, 'base64 -w0 "$(cat)"', file)
}

/** Draft chips whose clipboard is being read now. */
const grabbing = new Set<string>()

/** Tracks the draft's chips; a chip not seen before gets a thumbnail from the clipboard. */
async function noticeDraft($: Api, text: string): Promise<void> {
  const labels = imageLabels(text)
  const before = await read($, draft)
  if (labels.join() !== before.join()) await update($, draft, () => labels)
  const known = await read($, thumbs)
  for (const label of labels) {
    const key = `draft:${label}`
    if (known[key] !== undefined || pending.has(key) || grabbing.has(key)) continue
    grabbing.add(key)
    try {
      const base64 = (await herdrPaste($)) ?? (await sh($, `{ ${CLIPBOARD_IMAGE}; } | base64 -w0`, ''))
      if (base64) await makeThumbs($, key, [{ base64, label }])
      else await update($, thumbs, all => ({ ...all, [key]: null }))
    } finally {
      grabbing.delete(key)
    }
  }
}

/** A tool row or group with the thumbnails of the images its Reads answered under it. */
async function withReadThumbs($: Api, ui: UI, L: Layout, row: ReturnType<typeof toolRow>, calls: readonly Call[]) {
  const shown: Thumb[] = []
  for (const c of calls) {
    const source = c.tool_use_id ? readImage(c.tool, c.input, c.output) : null
    if (source && c.tool_use_id) shown.push(...(await thumbsFor($, c.tool_use_id, () => [source])))
  }
  if (!shown.length) return row
  return (
    <ui.Box flexDirection="column">
      {row}
      {thumbStrip(ui, L, shown, await picturesDrawn($))}
    </ui.Box>
  )
}

// --- Working spinners: a tool row whose call is still running, or whose background task (a shell, monitor or
// agent left running) has not ended, spins in a column left of its icon. No API lists background tasks, so each
// is noted from the tool call that started it and dropped on its end notification (or a TaskStop); an agent the
// engine reports ended is dropped too, in case its notification never came.

const bgTasks = atom({ plugin: 'sitrep', key: 'backgroundTasks' } as const, [])
/** Spinner frame, advanced by the ticker; read only by rows that spin, so only they redraw. */
const spinFrame = atom({ plugin: 'sitrep', key: 'spinFrame' } as const, 0)

const SPINNER = ['⠋', '⠙', '⠹', '⠸', '⠼', '⠴', '⠦', '⠧', '⠇', '⠏']
const SPIN_MS = 120
/** Cells the spinner column takes, left of the icon column (in the gap after the gutter). */
export const SPIN_COL = 2

/** Tool calls in flight now (foreground or not yet answered). */
const inFlight = new Set<string>()

/** The background task a finished tool call left running, if any. */
export function backgroundTask(call: Record<string, unknown>, result: unknown): BgTask | undefined {
  const out = (result && typeof result === 'object' ? result : {}) as Record<string, unknown>
  const toolUseId = typeof call.tool_use_id === 'string' ? call.tool_use_id : ''
  const id =
    call.tool === 'Bash' ? out.backgroundTaskId
    : call.tool === 'Monitor' ? out.taskId
    : call.tool === 'Agent' && out.status === 'async_launched' ? out.agentId
    : undefined
  return typeof id === 'string' && id && toolUseId ? { id, toolUseId, isAgent: call.tool === 'Agent' } : undefined
}

/** Ids of the tasks a `<task-notification>` delivery says have ended (any status but `running`). */
export function endedTaskIds(text: string): string[] {
  return [...text.matchAll(/<task-notification>([\s\S]*?)<\/task-notification>/g)].flatMap(([, body]) => {
    const id = /<task-id>\s*([^<\s]+)\s*<\/task-id>/.exec(body ?? '')?.[1]
    const status = /<status>\s*([^<\s]+)\s*<\/status>/.exec(body ?? '')?.[1]
    return id && status && status !== 'running' ? [id] : []
  })
}

async function dropTasks($: Api, ids: readonly string[]): Promise<void> {
  if (!ids.length) return
  const list = await read($, bgTasks)
  if (list.some(t => ids.includes(t.id))) await update($, bgTasks, all => all.filter(t => !ids.includes(t.id)))
}

let ticker: { cancel: () => void } | undefined
let ticks = 0

/** Ticks while anything spins; stops itself once nothing does. */
function startTicker($: Api): void {
  if (ticker) return
  ticker = $.clock.every(SPIN_MS, () => void tick($).catch(() => undefined))
}

async function tick($: Api): Promise<void> {
  let list = await read($, bgTasks)
  // A value stored before tasks named their row can never stop spinning: drop it.
  if (list.some(t => !t.toolUseId)) list = await update($, bgTasks, all => all.filter(t => t.toolUseId))
  if (!list.length && !inFlight.size) {
    ticker?.cancel()
    ticker = undefined
    // Work noted while this tick read found the ticker still set: start it again.
    if ((await read($, bgTasks)).length || inFlight.size) startTicker($)
    return
  }
  // About every 5 s: drop agents the engine says ended.
  if (++ticks % 40 === 0 && list.some(t => t.isAgent)) {
    const ended = new Set(['completed', 'failed', 'killed'])
    const agents = await $.agent.list()
    await dropTasks($, agents.filter(a => ended.has(a.taskStatus)).map(a => a.id))
  }
  await update($, spinFrame, f => (f + 1) % SPINNER.length)
}

/** The spinner glyph for a call that is still working, else undefined. */
async function spinnerFor($: Api, call: Pick<Call, 'tool_use_id' | 'isRunning'>): Promise<string | undefined> {
  const id = call.tool_use_id
  const list = await read($, bgTasks)
  if (!call.isRunning && !(id && list.some(t => t.toolUseId === id))) return undefined
  startTicker($)
  return SPINNER[(await read($, spinFrame)) % SPINNER.length]
}

/** A mod's hot-reload notice: `sitrep: reloaded (…)`, `sitrep: plugin.json changed — reloaded (…)`. */
export function isReloadNotice(text: string): boolean {
  return /^\W*[\w.@/-]+: (?:.* — )?reloaded\b/.test(text.trim())
}

/** The ask-user card's rule where the surface gives no width: the icon column plus the center block. */
const CARD_RULE = ICON_COL + CENTER

/** The ask-user card's padding on a terminal `W` wide: its rows start in the icon column, end with the center. */
export function cardPad(W: number): { left: number; right: number } {
  const L = layout(W)
  return { left: L.start, right: Math.max(0, W - L.start - ICON_COL - L.center) }
}

export const register: Register = on => {
  on('ui.render', { component: 'AssistantMessage' }, ($, e, next) => {
    const L = e.surface === 'terminal' && e.viewport ? layout(e.viewport.columns) : undefined
    const segs = segment(e.props.text)
    // The engine's own row cannot sit in a sized Box, so a centered reply is drawn here too.
    if (e.props.isSummary || (!L && !segs.some(s => s.kind === 'mark'))) return next(e)
    const { Box, Text, Markdown } = $.ui.resolve(e)
    // A gap above each reply block, so text never runs straight on from the tool rows before it.
    const body = (
      <Box key="reply" flexDirection="column" marginTop={e.props.isFirstOfReply ? 1 : 0}>
        {segs.map((s, i) =>
          s.kind === 'table' ? (
            <Box key={`t${i}`} marginTop={s.gap && i > 0 ? 1 : 0} marginLeft={ICON_COL} flexDirection="column">
              {(() => {
                const lines = L ? renderTable(s.table, L.center) : null
                if (!L) return <Markdown text={s.text} />
                if (!lines) return <Markdown text={tableCards(s.table)} />
                return lines.map((l, k) => (
                  <Text key={k} bold={l.head} wrap="truncate-end">
                    {l.text}
                  </Text>
                ))
              })()}
            </Box>
          ) : s.kind === 'plain' ? (
            <Box key={`p${i}`} marginTop={s.gap && i > 0 ? 1 : 0} marginLeft={ICON_COL}>
              <Markdown text={s.text} />
            </Box>
          ) : (
            <Box key={`m${i}`} flexDirection="row" marginTop={s.gap && i > 0 ? 1 : 0} marginLeft={s.indent}>
              <Box width={ICON_COL} flexShrink={0}>
                <Text color={s.mark.color}>{s.mark.icon}</Text>
              </Box>
              <Box flexDirection="column" flexGrow={1} flexShrink={1}>
                <Markdown text={boldHead(s.head)} />
                {s.rest ? <Markdown text={s.rest} dimColor /> : null}
              </Box>
            </Box>
          ),
        )}
      </Box>
      )
    if (!L) return body
    return (
      <Box marginLeft={L.start} width={ICON_COL + L.center} flexShrink={0} flexDirection="column">
        {body}
      </Box>
    )
  })

  on('tool.call', async ($, e, next) => {
    const startedAt = await $.clock.now()
    timing.set(e.tool_use_id, { startedAt })
    inFlight.add(e.tool_use_id)
    try {
      const r = await next(e)
      // A subagent's own background work ends in its loop, not ours: no spinner that would never stop.
      const task = e.agentId ? undefined : backgroundTask(e as Record<string, unknown>, r.result)
      if (task) {
        await update($, bgTasks, all => [...all.filter(t => t.id !== task.id), task])
        startTicker($)
      }
      if (e.tool === 'TaskStop' && !r.isError) {
        const stopped = e as { task_id?: unknown; shell_id?: unknown }
        const id = typeof stopped.task_id === 'string' ? stopped.task_id : stopped.shell_id
        if (typeof id === 'string') await dropTasks($, [id])
      }
      return r
    } finally {
      inFlight.delete(e.tool_use_id)
      timing.set(e.tool_use_id, { startedAt, ms: (await $.clock.now()) - startedAt })
    }
  })

  on('ui.render', { component: 'ToolUse' }, async ($, e, next) => {
    if (e.surface !== 'terminal' || !e.viewport || e.props.isExpanded) return next(e)
    const ui = $.ui.resolve(e)
    const L = layout(e.viewport.columns)
    return withReadThumbs($, ui, L, toolRow(ui, e.props, L, undefined, await spinnerFor($, e.props)), [e.props])
  })

  // The row carries the result's summary; ctrl+o shows the result itself.
  on('ui.render', { component: 'ToolResult' }, ($, e, next) => {
    if (e.surface !== 'terminal' || !e.viewport || e.props.isExpanded) return next(e)
    const { Box } = $.ui.resolve(e)
    return <Box />
  })

  on('ui.render', { component: 'ToolGroup' }, async ($, e, next) => {
    if (e.surface !== 'terminal' || !e.viewport || e.props.isExpanded) return next(e)
    const ui = $.ui.resolve(e)
    const L = layout(e.viewport.columns)
    const spins = await Promise.all(e.props.calls.map(c => spinnerFor($, c)))
    const rows = <ui.Box flexDirection="column">{e.props.calls.map((c, i) => toolRow(ui, c, L, c.tool_use_id ?? String(i), spins[i]))}</ui.Box>
    return withReadThumbs($, ui, L, rows, e.props.calls)
  })

  on('ui.render', { component: 'UserMessage' }, async ($, e, next) => {
    const from = e.props.from
    if (from && !e.props.isExpanded) {
      const ui = $.ui.resolve(e)
      return iconRow(ui, e.surface === 'terminal' ? e.viewport?.columns : undefined, ICONS.message, `@${from.name} ${oneLine(e.props.text)}`)
    }
    // The person's own prompt: its band full width, its text centered like a reply with `> ` in the icon
    // column (padding, not margin, so the band's fill runs edge to edge), pasted images under it.
    if (e.surface !== 'terminal' || !e.viewport) return next(e)
    const ui = $.ui.resolve(e)
    const L = layout(e.viewport.columns)
    const text = e.props.text
    const shown = /\[Image #\d+\]/.test(text) ? await thumbsFor($, `msg:${hash(text)}`, () => pastedImages($, text)) : []
    return (
      <ui.Box flexDirection="column">
        <ui.Box
          backgroundColor="userMessageBackground"
          paddingBottom={1}
          paddingLeft={L.start + ICON_COL - ENGINE_BULLET}
          paddingRight={Math.max(0, e.viewport.columns - L.start - ICON_COL - L.center)}
          flexDirection="column"
        >
          {await next(e)}
        </ui.Box>
        {shown.length ? thumbStrip(ui, L, shown, await picturesDrawn($)) : null}
      </ui.Box>
    )
  })

  on('prompt.edit', async ($, e, next) => {
    const r = await next(e)
    if (r.text.includes('[Image #') || e.text.includes('[Image #')) void noticeDraft($, r.text).catch(() => undefined)
    return r
  })

  on('prompt.change', async ($, e, next) => {
    const r = await next(e)
    void noticeDraft($, e.text).catch(() => undefined)
    return r
  })

  // A background task's end notification stops its spinner.
  on('prompt.submit', async ($, e, next) => {
    if (e.origin.kind === 'task-notification') await dropTasks($, endedTaskIds(e.text)).catch(() => undefined)
    return next(e)
  })

  // The images of the draft, above the prompt box, so what is about to be sent can be checked.
  on('ui.render', { component: 'AbovePrompt' }, async ($, e, next) => {
    if (e.surface !== 'terminal' || !e.viewport) return next(e)
    const labels = await read($, draft)
    if (!labels.length) return next(e)
    const known = await read($, thumbs)
    const shown = labels.flatMap(l => known[`draft:${l}`] ?? [])
    if (!shown.length) return next(e)
    const ui = $.ui.resolve(e)
    return (
      <ui.Box flexDirection="column">
        {await next(e)}
        {thumbStrip(ui, layout(e.viewport.columns), shown, await picturesDrawn($))}
      </ui.Box>
    )
  })

  // An AskUserQuestion dialog as a card: a dim rule edge to edge above it and,
  // in the terminal, its rows in the transcript's icon column and center block. The engine still draws
  // and answers the dialog; this only frames it.
  on('ui.render', { component: 'AskUserQuestion' }, async ($, e, next) => {
    const { Box, Text } = $.ui.resolve(e)
    const W = e.surface === 'terminal' ? e.viewport?.columns : undefined
    const pad = W ? cardPad(W) : { left: 0, right: 0 }
    return (
      <Box flexDirection="column">
        <Text dimColor>{'\u2500'.repeat(W ?? CARD_RULE)}</Text>
        <Box flexDirection="column" paddingLeft={pad.left} paddingRight={pad.right}>
          {await next(e)}
        </Box>
      </Box>
    )
  })

  // No hint line under the prompt: no mode pill, shortcuts, agent count or plugin labels (status line has it).
  on('ui.render', { component: 'PromptHint' }, ($, e, next) => {
    if (e.surface !== 'terminal') return next(e)
    const { Box } = $.ui.resolve(e)
    return <Box />
  })

  on('ui.render', { component: 'TurnDuration' }, ($, e, next) => {
    if (e.props.waitingFor || e.props.isExpanded) return next(e)
    const ui = $.ui.resolve(e)
    const W = e.surface === 'terminal' ? e.viewport?.columns : undefined
    // A duration belongs in the gutter; only a page too narrow for one centers it.
    if (W && layout(W).gutter)
      return (
        <ui.Box width={layout(W).gutter} flexShrink={0}>
          <ui.Text dimColor>{gutterText(undefined, e.props.durationMs)}</ui.Text>
        </ui.Box>
      )
    return iconRow(ui, W, ICONS.clock, duration(e.props.durationMs))
  })

  // The engine's own one-line rows: its bullet in the icon column, its text in the center column.
  on('ui.render', { component: ['InfoNotice', 'Spinner', 'CommandOutput', 'ToolProgress'] }, async ($, e, next) => {
      // A mod's hot reload announces itself on every edit (`sitrep: plugin.json changed — reloaded (…)`): dev noise.
      const { Box } = $.ui.resolve(e)
      if ((e.component === 'InfoNotice' || e.component === 'CommandOutput') && isReloadNotice(e.props.text)) return <Box />
      if (e.surface !== 'terminal' || !e.viewport) return next(e)
      const L = layout(e.viewport.columns)
      return (
        <Box
          marginLeft={L.start + ICON_COL - ENGINE_BULLET}
          marginRight={Math.max(0, e.viewport.columns - L.start - ICON_COL - L.center)}
          flexDirection="column"
        >
          {await next(e)}
        </Box>
      )
    })
}
