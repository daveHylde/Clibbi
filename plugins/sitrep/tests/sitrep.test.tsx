import { expect, test } from 'claude-code/testing'

import { backgroundTask, endedTaskIds, boldHead, halfBlocks, thumbSize, duration, formatDuration, gutterText, freshPaste, hash, head, imageLabels, layout, pngSize, readImage, segment, summarize, renderTable, tableCards, splitTables, columnWidths, wrapCell, cellWidth, plainInline } from '../hooks/register'

const REPLY = 'Intro line.\n\n✔ PR #2201 merged: CI green.\n\nℹ Two decisions:\n- one\n- two\n\n```\n✘ not a mark\n```\n\n➜ I remove the worktree.'

test('segments mark lines, keeps fences plain', () => {
  const kinds = segment(REPLY).map(s => s.kind)
  expect(kinds).toEqual(['plain', 'mark', 'mark', 'plain', 'mark'])
  const info = segment(REPLY)[2]
  expect(info?.kind === 'mark' && info.rest).toBe('- one\n- two')
})

test('bolds the lead fragment only when plain', () => {
  expect(boldHead('PR merged: CI green.')).toBe('**PR merged:** CI green.')
  expect(boldHead('`x.ts` fixed: yes')).toBe('`x.ts` fixed: yes')
  expect(duration(183000)).toBe('3m 3s')
})

for (const surface of ['terminal', 'desktop'] as const) {
  test(`${surface}: marks become colored icons`, async $ => {
    const ui = await $.ui.mount({
      plugin: 'sitrep', surface, component: 'AssistantMessage',
      props: { text: REPLY, isFirstOfReply: true },
    })
    const ok = await ui.find({ type: 'Text', text: /\u{f05e1}/u })
    expect(ok?.props).toMatchObject({ color: 'success' })
    const next = await ui.find({ type: 'Text', text: /\u{f0057}/u })
    expect(next?.props).toMatchObject({ color: 'suggestion' })
    expect(await ui.find({ type: 'Text', text: /\u{f015a}/u })).toBeUndefined()
    await ui.unmount()
  })

  test(`${surface}: the all-done mark becomes a checkered flag`, async $ => {
    const ui = await $.ui.mount({
      plugin: 'sitrep', surface, component: 'AssistantMessage',
      props: { text: '✔ Merged.\n\n⚑ All done, delete session', isFirstOfReply: true },
    })
    const done = await ui.find({ type: 'Text', text: /\u{f0211}/u })
    expect(done?.props).toMatchObject({ color: 'merged' })
    await ui.unmount()
  })
}

test('layout centers the 75-column block and drops gutter and right column when narrow', () => {
  expect(layout(200)).toEqual({ gutter: 14, start: 61, center: 75, right: 36 })
  expect(layout(100)).toEqual({ gutter: 14, start: 18, center: 75, right: 0 })
  expect(layout(80)).toEqual({ gutter: 0, start: 1, center: 75, right: 0 })
})

test('centers a reply at the center column', async $ => {
  const ui = await $.ui.mount({
    plugin: 'sitrep', surface: 'terminal', component: 'AssistantMessage',
    props: { text: 'Plain reply.', isFirstOfReply: true },
    viewport: { columns: 200, rows: 40 },
  })
  expect((await ui.find({ type: 'Box' }))?.props).toMatchObject({ marginLeft: 61, width: 78 })
  await ui.unmount()
})

test('a gap opens each reply, not its later blocks', async $ => {
  for (const isFirstOfReply of [true, false]) {
    const ui = await $.ui.mount({
      plugin: 'sitrep', surface: 'terminal', component: 'AssistantMessage',
      props: { text: 'Plain reply.', isFirstOfReply },
      viewport: { columns: 200, rows: 40 },
    })
    expect((await ui.find({ key: 'reply' }))?.props).toMatchObject({ marginTop: isFirstOfReply ? 1 : 0 })
    await ui.unmount()
  }
})

test('rows: head, gutter and summaries', () => {
  expect(head('Bash', { command: 'go test ./...', description: 'run tests' })).toEqual({ text: 'run tests', isDim: false })
  expect(head('Read', { file_path: '/home/x/a.go' })).toEqual({ text: '~/a.go', isDim: true })
  expect(formatDuration(64000)).toBe('1m04')
  expect(gutterText(undefined, 3000)).toBe('            3s')
  const call = { tool: 'Edit', input: {}, isRunning: false, isErrored: false, isInterrupted: false }
  const edit = summarize({ ...call, output: { structuredPatch: [{ lines: [' a', '+b', '+c', '-d'] }] } }, 1000, true)
  expect(edit.map(p => p.text).join('')).toBe('+2/-1')
  const read = summarize({ ...call, tool: 'Read', output: { type: 'text', file: { numLines: 42 } } }, 1000, true)
  expect(read).toEqual([{ text: '42 lines', color: 'green' }])
})

test('a tool row draws icon, head, summary and the file touched; its result hides', async $ => {
  const ui = await $.ui.mount({
    plugin: 'sitrep', surface: 'terminal', component: 'ToolUse',
    props: {
      tool_use_id: 't1', tool: 'Edit', input: { file_path: '/home/x/tb.go', old_string: 'a', new_string: 'b' },
      isRunning: false, isErrored: false, isInterrupted: false, isExpanded: false,
      output: { filePath: '/home/x/tb.go', structuredPatch: [{ oldStart: 1, oldLines: 1, newStart: 1, newLines: 1, lines: ['-a', '+b'] }] },
    },
    viewport: { columns: 200, rows: 40 },
  })
  expect((await ui.find({ type: 'Text', text: /\u{f0cb6}/u }))?.props).toMatchObject({ color: 'yellow' })
  expect(await ui.find({ type: 'Text', text: '~/tb.go' })).toBeDefined()
  expect(await ui.find({ type: 'Text', text: 'tb.go' })).toBeDefined()
  expect(await ui.find({ type: 'Text', text: '+1' })).toBeDefined()
  await ui.unmount()
  const res = await $.ui.mount({
    plugin: 'sitrep', surface: 'terminal', component: 'ToolResult',
    props: { tool_use_id: 't1', tool: 'Edit', output: {}, isErrored: false, isExpanded: false },
    viewport: { columns: 200, rows: 40 },
  })
  expect(await res.find({ type: 'Text' })).toBeUndefined()
  await res.unmount()
})

test('engine notices sit in the centered block', async $ => {
  const ui = await $.ui.mount({
    plugin: 'sitrep', surface: 'terminal', component: 'InfoNotice',
    props: { text: 'Context left: 10%', command: null },
    viewport: { columns: 200, rows: 40 },
  })
  expect((await ui.find({ type: 'Box' }))?.props).toMatchObject({ marginLeft: 62, marginRight: 61 })
  await ui.unmount()
})

for (const text of [
  'sitrep: reloaded (2 hooks: ui.render, tool.call)',
  'sitrep: plugin.json changed — reloaded (modules: hooks/register.tsx unchanged; 2 hooks: ui.render, tool.call)',
])
  test(`hides the mod reload notice: ${text.slice(0, 30)}`, async $ => {
    const ui = await $.ui.mount({
      plugin: 'sitrep', surface: 'terminal', component: 'InfoNotice',
      props: { text, command: null },
      viewport: { columns: 200, rows: 40 },
    })
    expect(await ui.find({ type: 'Text' })).toBeUndefined()
    await ui.unmount()
  })

test('image thumbnails: PNG size, image Reads only, stable keys', () => {
  const png = 'iVBORw0KGgoAAAANSUhEUgAAACgAAAAUAQMAAADFiO34AAAAIGNIUk0AAHomAACAhAAA+gAAAIDoAAB1MAAA6mAAADqYAAAXcJy6UTwAAAADUExURf8AABniCTcAAAAHdElNRQfqDAMJHAfbjCPaAAAAJXRFWHRkYXRlOmNyZWF0ZQAyMDI2LTEyLTAzVDA5OjI4OjA3KzAwOjAwT/94ZAAAACV0RVh0ZGF0ZTptb2RpZnkAMjAyNi0xMi0wM1QwOToyODowNyswMDowMD6iwNgAAAAodEVYdGRhdGU6dGltZXN0YW1wADIwMjYtMTItMDNUMDk6Mjg6MDcrMDA6MDBpt+EHAAAADElEQVQI12NgGBgAAAB4AAHa7aJXAAAAAElFTkSuQmCC'
  expect(pngSize(png)).toEqual({ width: 40, height: 20 })
  expect(pngSize('aGVsbG8gd29ybGQgdGhpcyBpcyBub3QgYSBwbmcgYXQgYWxs')).toBeNull()
  expect(readImage('Read', { file_path: '/a/b.png' }, { type: 'image', file: { base64: png } })).toEqual({ base64: png, label: 'b.png' })
  expect(readImage('Read', { file_path: '/a/b.ts' }, { type: 'text', file: {} })).toBeNull()
  expect(hash('[Image #1] hi')).toBe(hash('[Image #1] hi'))
})

test('half-block raster: upper pixel foreground, lower background', () => {
  const rgb = Uint8Array.of(255, 0, 0, 0, 0, 255) // 1 column, 2 pixel rows: red over blue
  const words = new Uint32Array(Uint8Array.from(atob(halfBlocks(rgb, 1, 1)), c => c.charCodeAt(0)).buffer)
  expect([...words]).toEqual([0x2580, 0xff0000, 0x0000ff])
  expect(thumbSize(40, 20)).toEqual({ columns: 34, rows: 8 })
  expect(thumbSize(4000, 10)).toEqual({ columns: 75, rows: 1 })
  expect(thumbSize(2000, 146)).toEqual({ columns: 75, rows: 3 })
})

test('freshPaste picks the newest unshown herdr paste from the last seconds', () => {
  const lines = ['100 /p/a.png', '108 /p/b.png', '109 /p/c.png']
  expect(freshPaste(lines, 110, new Set())).toBe('/p/c.png')
  expect(freshPaste(lines, 110, new Set(['/p/c.png']))).toBe('/p/b.png')
  expect(freshPaste(lines, 125, new Set())).toBeNull()
  expect(freshPaste([], 110, new Set())).toBeNull()
})

test('imageLabels lists each draft chip once, in order', () => {
  expect(imageLabels('a [Image #2] b [Image #10] [Image #2]')).toEqual(['[Image #2]', '[Image #10]'])
  expect(imageLabels('no images')).toEqual([])
})


test('notes a task each background call left running', () => {
  expect(backgroundTask({ tool: 'Bash', tool_use_id: 'u1', command: 'bun run test:ci' }, { backgroundTaskId: 'b1' }))
    .toEqual({ id: 'b1', toolUseId: 'u1', isAgent: false })
  expect(backgroundTask({ tool: 'Bash', tool_use_id: 'u1', command: 'ls' }, { stdout: '' })).toBeUndefined()
  expect(backgroundTask({ tool: 'Monitor', tool_use_id: 'u2' }, { taskId: 'm1' })?.id).toBe('m1')
  expect(backgroundTask({ tool: 'Agent', tool_use_id: 'u3' }, { status: 'async_launched', agentId: 'a1' }))
    .toEqual({ id: 'a1', toolUseId: 'u3', isAgent: true })
  expect(backgroundTask({ tool: 'Agent', tool_use_id: 'u3' }, { status: 'completed', agentId: 'a1' })).toBeUndefined()
})

test('reads ended task ids off notifications', () => {
  const note = (id: string, status: string) => `<task-notification>\n<task-id>${id}</task-id>\n<status>${status}</status>\n</task-notification>`
  expect(endedTaskIds(`${note('b1', 'completed')}\n${note('b2', 'running')}\n${note('b3', 'killed')}`)).toEqual(['b1', 'b3'])
  expect(endedTaskIds('<task-notification><task-id>m1</task-id><event>line</event></task-notification>')).toEqual([])
})

test('a background shell row spins left of its icon until stopped', async ($, on) => {
  on('clock.now', () => ({ value: 1000 }))
  on('clock.every', () => ({ value: undefined }))
  on('tool.call', (_, e) => ({ result: e.tool === 'Bash' ? { backgroundTaskId: 'b1', stdout: '', stderr: '', interrupted: false } : {} }))
  await $.tool.call({ tool: 'Bash', tool_use_id: 'u1', command: 'bun run test:ci', description: 'Rerun gate', run_in_background: true })
  const row = {
    plugin: 'sitrep', surface: 'terminal', component: 'ToolUse',
    props: { tool_use_id: 'u1', tool: 'Bash', input: { command: 'bun run test:ci', description: 'Rerun gate' }, isRunning: false, isErrored: false, isInterrupted: false, isExpanded: false },
    viewport: { columns: 200, rows: 40 },
  } as const
  const ui = await $.ui.mount(row)
  expect((await ui.find({ type: 'Text', text: /^[⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏]$/ }))?.props).toMatchObject({ color: 'magenta' })
  await ui.unmount()
  await $.tool.call({ tool: 'TaskStop', task_id: 'b1' })
  const done = await $.ui.mount(row)
  expect(await done.find({ type: 'Text', text: /^[⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏]$/ })).toBeUndefined()
  await done.unmount()
})

const ASK = {
  tool: 'AskUserQuestion',
  tool_use_id: 'ask1',
  questions: [{ question: 'Pick one?', header: 'Pick', multiSelect: false, options: [{ label: 'Alpha', description: 'first' }, { label: 'Beta', description: 'second' }] }],
}

test('terminal: the ask-user card rules the full width and keeps the engine dialog in the center block', async $ => {
  const ui = await $.ui.mount({
    plugin: 'sitrep', surface: 'terminal', component: 'AskUserQuestion', props: ASK,
    viewport: { columns: 200, rows: 40 },
  })
  expect((await ui.find({ type: 'Text', text: /^─+$/ }))?.props).toMatchObject({ dimColor: true })
  expect((await ui.find({ type: 'Text', text: /^─+$/ }))?.text).toHaveLength(200)
  const tree = JSON.stringify(await ui.drawn())
  expect(tree).toContain('"paddingLeft":61,"paddingRight":61')
  // The engine still draws, and so answers, the dialog.
  expect(tree).toContain('"type":"engine"')
  await ui.unmount()
})

test('desktop: the ask-user card rules the center width around the engine dialog', async $ => {
  const ui = await $.ui.mount({ plugin: 'sitrep', surface: 'desktop', component: 'AskUserQuestion', props: ASK })
  expect((await ui.find({ type: 'Text', text: /^─+$/ }))?.text).toHaveLength(78)
  expect(JSON.stringify(await ui.drawn())).toContain('"type":"engine"')
  await ui.unmount()
})

const WIDE = [
  '**Worth bringing over**',
  '',
  '| Pibbi feature | What it does | Clibbi today |',
  '|---|---|---|',
  '| Auto-continue on rate limits | When a run stops on a usage limit, it waits for the reset and sends "continue". Typing anything cancels it. | Nothing. The statusline only shows the limit bars. |',
  '| Unused-feature report | Lists skills, tools and commands that were never used. | `/usage-stats:stats` shows only the most-used names per kind. |',
  '',
  'After the table.',
].join('\n')

test('tables split out of plain text and mark lines, not out of fences', () => {
  expect(segment(WIDE).map(s => [s.kind, s.gap])).toEqual([['plain', false], ['table', true], ['plain', true]])
  expect(segment('✔ Done:\n| a | b |\n|---|---|\n| 1 | 2 |').map(s => s.kind)).toEqual(['mark', 'table'])
  expect(splitTables(['```', '| a | b |', '|---|---|', '```']).map(s => s.kind)).toEqual(['plain'])
  const t = segment(WIDE)[1]
  expect(t?.kind === 'table' && t.table.rows.length).toBe(2)
})

test('a table always fits the center column, wrapping its cells', () => {
  const t = segment(WIDE)[1]
  if (t?.kind !== 'table') throw new Error('no table')
  for (const width of [75, 50, 30]) {
    const lines = renderTable(t.table, width)
    expect(lines).not.toBeNull()
    for (const l of lines ?? []) expect(cellWidth(l.text)).toBeLessThanOrEqual(width)
    // Every line of the grid is the same width, so the borders line up.
    expect(new Set((lines ?? []).map(l => cellWidth(l.text))).size).toBe(1)
  }
  const lines = renderTable(t.table, 75) ?? []
  expect(lines[0]?.text.startsWith('┌')).toBe(true)
  expect(lines.some(l => l.head && l.text.includes('Pibbi feature'))).toBe(true)
  expect(lines.some(l => l.text.includes('/usage-stats:stats'))).toBe(true)
  expect(lines.some(l => l.text.includes('`'))).toBe(false)
})

test('a narrow table keeps its natural widths', () => {
  const lines = renderTable({ head: ['a', 'bb'], align: ['left', 'right'], rows: [['1', '2']] }, 75) ?? []
  expect(lines.map(l => l.text)).toEqual(['┌───┬────┐', '│ a │ bb │', '├───┼────┤', '│ 1 │  2 │', '└───┴────┘'])
})

test('column widths: short columns keep theirs, the rest share, null when too many', () => {
  expect(columnWidths([3, 100, 50], [3, 9, 9], 60)).toEqual([3, 36, 21])
  expect(columnWidths([3, 4], [3, 4], 60)).toEqual([3, 4])
  expect(columnWidths([28, 105, 60], [13, 9, 18], 65)).toEqual([15, 26, 24])
  expect(columnWidths([40, 40, 40, 40, 40, 40, 40, 40], [30, 30, 30, 30, 30, 30, 30, 30], 60)).toEqual([8, 8, 8, 8, 7, 7, 7, 7])
  expect(columnWidths(Array(12).fill(20), Array(12).fill(5), 60)).toBeNull()
  expect(wrapCell('a verylongword here', 5)).toEqual(['a', 'veryl', 'ongwo', 'rd', 'here'])
  expect(plainInline('`x` **b** [l](u) a\\|b')).toBe('x b l a|b')
})

test('a table with too many columns becomes one block per row', () => {
  const head = Array.from({ length: 12 }, (_, i) => `h${i}`)
  const t = { head, align: head.map(() => 'left' as const), rows: [head.map(h => `${h}-value`)] }
  expect(renderTable(t, 75)).toBeNull()
  expect(tableCards(t)).toContain('- **h0:** h0-value')
})

test('terminal: a reply table draws as fitted lines', async $ => {
  const ui = await $.ui.mount({
    plugin: 'sitrep', surface: 'terminal', component: 'AssistantMessage',
    props: { text: WIDE, isFirstOfReply: true },
    viewport: { columns: 200, rows: 40 },
  })
  const top = await ui.find({ type: 'Text', text: /^┌/ })
  expect(top?.props).toMatchObject({ wrap: 'truncate-end' })
  expect(await ui.find({ type: 'Text', text: /Pibbi feature/ })).toBeDefined()
  await ui.unmount()
})
