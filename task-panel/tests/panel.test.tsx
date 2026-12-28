import { expect, test } from 'claude-code/testing'

const PANE = {
  plugin: 'task-panel',
  component: 'Pane',
  requestId: 'tasks',
  props: { title: 'Tasks', isFocused: false, bodyColumns: 40, placement: 'dock', scroll: { offset: 0, bodyRows: 20 }, view: {} },
} as const

test('tracked items appear, red above green, and expand on press', async ($, on) => {
  on('command.register', () => ({ value: { command: 'tracker' } }))
  on('tool.register', () => ({ value: { name: 'mcp__task-panel__track' } }))
  on('ui.open', () => ({ value: { isPlaced: true } }))
  let t = 1_000_000
  on('clock.now', () => ({ value: (t += 1000) }))
  on('session.start', (_, e) => ({ cwd: e.cwd }))

  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  await $.tool.run({ tool: 'mcp__task-panel__track', name: 'Lenovo SSH', state: 'done', detail: 'Key auth works' } as any)
  await $.tool.run({ tool: 'mcp__task-panel__track', name: 'OneDrive', state: 'waiting_on_user', detail: 'Pick repair or reinstall' } as any)

  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  const texts = (await ui.findAll({ type: 'Text' })).map(t => t.text).join('|')
  expect(texts.indexOf('OneDrive') < texts.indexOf('Lenovo SSH')).toBe(true)

  await ui.press({ key: 'task-a:onedrive' } as any)
  expect((await ui.find({ type: 'Text', text: /Pick repair/ }))?.text).toBe('Pick repair or reinstall')
  await ui.unmount()
})

// The live status file the Agent Dock reads: ~/.claude/task-panel/<session>.status.json
// Held answers a test releases: a clock.after timer, an AskUserQuestion dialog.
const held: { timer?: () => void; answer?: () => void } = {}

function fakeHost(on: any, files: Map<string, string>, clock: { t: number }) {
  on('clock.after', () => new Promise(r => (held.timer = () => r({ value: undefined }))))
  on('command.register', () => ({ value: { command: 'tracker' } }))
  on('tool.register', () => ({ value: { name: 'mcp__task-panel__track' } }))
  on('ui.open', () => ({ value: { isPlaced: true } }))
  on('clock.now', () => ({ value: clock.t }))
  on('env.get', (_: any, e: any) => ({ value: e.name === 'HOME' ? '/home/u' : undefined }))
  on('session.id', () => ({ value: 'sess-1' }))
  on('session.info', () => ({ value: { transcriptPath: '/home/u/t.jsonl', os: 'linux' } }))
  on('fs.write', (_: any, e: any) => {
    files.set(e.path, e.text)
    return { value: undefined }
  })
  on('process.run', (_: any, e: any) => {
    const argv: string[] = e.argv
    if (argv[0] === '/bin/mv') {
      files.set(argv[3], files.get(argv[2]) ?? '')
      files.delete(argv[2])
      return { value: { exitCode: 0, stdout: '', stderr: '' } }
    }
    if (argv.join(' ').includes('custom-title'))
      return { value: { exitCode: 0, stdout: '{"type":"custom-title","customTitle":"Dock Work","sessionId":"sess-1"}\n', stderr: '' } }
    if (argv.join(' ').includes('PPID')) return { value: { exitCode: 0, stdout: '4242\nclaude\n', stderr: '' } }
    return { value: { exitCode: 0, stdout: '', stderr: '' } }
  })
  on('session.start', (_: any, e: any) => ({ cwd: e.cwd }))
  on('tool.call', (_: any, e: any) =>
    e.tool === 'AskUserQuestion' ? new Promise(r => (held.answer = () => r({ result: 'Yes' }))) : { result: 'ok' },
  )
  on('turn.start', (_: any, e: any) => ({ turnId: e.turnId }))
  on('turn.complete', (_: any, e: any) => ({ text: e.answer }))
  on('session.state', (_: any, e: any) => ({ status: e.status }))
  on('session.end', (_: any, e: any) => ({ sessionId: e.sessionId }))
}

const FILE = '/home/u/.claude/task-panel/sess-1.status.json'
const settle = async ($: any) => {
  for (let i = 0; i < 5; i++) await new Promise(r => setTimeout(r, 5))
}

test('status file: start, running/idle, activity, prompt, error, end', async ($, on) => {
  const files = new Map<string, string>()
  const clock = { t: 5_000_000 }
  fakeHost(on, files, clock)
  const read = () => JSON.parse(files.get(FILE) ?? 'null')

  await $.session.start({ cwd: '/work/my-project', surface: 'terminal', isInteractive: true })
  await settle($)
  let s = read()
  expect(s.v).toBe(1)
  expect(s.session).toBe('sess-1')
  expect(s.cwd).toBe('/work/my-project')
  expect(s.name).toBe('Dock Work')
  expect(s.pid).toBe(4242)
  expect(s.iterm).toBe(null)
  expect(s.turn).toBe('idle')
  expect(s.prompt).toBe(null)
  expect(s.error).toBe(null)
  expect(files.has(`${FILE}.tmp`)).toBe(false)

  clock.t += 10_000
  await $.turn.start({ text: 'secret prompt text', turnId: 'turn-1' } as any)
  await settle($)
  s = read()
  expect(s.turn).toBe('running')
  expect(s.turnSince).toBe(clock.t)
  expect(JSON.stringify(s).includes('secret')).toBe(false)

  clock.t += 5_000
  await $.tool.call({ tool: 'Bash', command: 'ls' } as any)
  await settle($)
  expect(read().lastActivity).toBe(clock.t)
  expect(read().turnSince).toBe(clock.t - 5_000)

  // Bumps inside a second are held, then the last one is written when it is up.
  const before = clock.t
  clock.t += 200
  await $.tool.call({ tool: 'Read', file_path: '/x' } as any)
  await settle($)
  expect(read().lastActivity).toBe(before)
  held.timer?.()
  await settle($)
  expect(read().lastActivity).toBe(clock.t)

  // An AskUserQuestion dialog is open for as long as its tool call runs.
  clock.t += 2_000
  const asked = $.tool.call({ tool: 'AskUserQuestion', questions: [] } as any)
  await settle($)
  expect(read().prompt).toBe('question')
  held.answer?.()
  await asked
  await settle($)
  expect(read().prompt).toBe(null)

  clock.t += 1_000
  await $.session.state({ status: 'waiting', waitingFor: 'permission prompt' })
  await settle($)
  expect(read().prompt).toBe('permission')
  await $.session.state({ status: 'busy' })
  await settle($)
  expect(read().prompt).toBe(null)
  await $.session.state({ status: 'waiting', waitingFor: 'input needed' })
  await settle($)
  expect(read().prompt).toBe('question')
  await $.session.state({ status: 'busy' })

  clock.t += 3_000
  await $.turn.complete({ answer: 'x', durationMs: 9000, isAborted: false, turnId: 'turn-1', reason: 'error' } as any)
  await settle($)
  s = read()
  expect(s.turn).toBe('idle')
  expect(s.turnSince).toBe(clock.t)
  expect(typeof s.error).toBe('string')

  clock.t += 1_000
  await $.turn.start({ text: '', turnId: 'turn-2' } as any)
  await settle($)
  expect(read().error).toBe(null)
  await $.turn.complete({ answer: 'ok', durationMs: 10, isAborted: false, turnId: 'turn-2', reason: 'answer' } as any)

  await $.session.end({ reason: 'prompt_input_exit', sessionId: 'sess-1', resume: { id: 'sess-1' } } as any)
  await settle($)
  s = read()
  expect(s.ended).toBe(true)
  expect(s.turn).toBe('idle')
})

test('status file: a mod reload (unload) does not mark the session ended', async ($, on) => {
  const files = new Map<string, string>()
  const clock = { t: 7_000_000 }
  fakeHost(on, files, clock)

  await $.session.start({ cwd: '/work/other', surface: 'terminal', isInteractive: true })
  await settle($)
  await $.session.end({ reason: 'unload', sessionId: 'sess-1', resume: { id: 'sess-1' } } as any)
  await settle($)
  expect(JSON.parse(files.get(FILE) ?? '{}').ended).toBe(undefined)
})
