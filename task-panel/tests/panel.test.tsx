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
