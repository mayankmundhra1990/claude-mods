import type { EngineInterface, Register } from 'claude-code'

import type { Task, TaskState } from '../types'

const PANE = 'tasks'
const TITLE = 'Tasks'
const TASKS = { plugin: 'task-panel', key: 'tasks' } as const
const EXPANDED = { plugin: 'task-panel', key: 'expanded' } as const

// Red first, then yellow, blue, green.
const ORDER: Record<TaskState, number> = { red: 0, yellow: 1, blue: 2, green: 3 }
const COLOR: Record<TaskState, string> = {
  red: '#ef4444',
  yellow: '#eab308',
  blue: '#3b82f6',
  green: '#22c55e',
}
const LABEL: Record<TaskState, string> = {
  red: 'waiting on you',
  yellow: 'waiting on agent',
  blue: 'in progress',
  green: 'done',
}
const FROM_TOOL: Record<string, TaskState> = {
  waiting_on_user: 'red',
  waiting_on_agent: 'yellow',
  in_progress: 'blue',
  done: 'green',
}
// Done items drop off after this many hours, unless the session sets its own
// (`/tracker hours N`, or the ⏱ label in the strip), kept per session in
// ~/.claude/task-panel/<session>.settings.json.
const DEFAULT_DONE_HOURS = 48

const GUIDANCE = [
  '# Tasks panel (mandatory)',
  'The user sees a "Tasks" strip beside this session listing what you are doing for them. They rely on it to keep track of many agents at once, so keep it accurate with the `track` tool (mcp__task-panel__track). It costs nothing to call and needs no mention in your reply.',
  'States and colours:',
  '- `waiting_on_user` (red): you need something only the user can give: an answer, an approval, a login, a file. The detail says exactly what you need.',
  '- `waiting_on_agent` (yellow): queued work you will do but have not started, or work waiting on a background agent, a timer, a deploy or another system.',
  '- `in_progress` (blue): what you are actively working on right now.',
  '- `done` (green): finished, with the evidence in the detail (a path, an ID, a URL, a number).',
  'Rules:',
  '1. When the user asks for something, add it as `in_progress` (or `waiting_on_agent` if it queues behind other work) before you start.',
  '2. Before you end any turn: every item must be in its true state. If your reply asks the user a question or needs their approval, that item is `waiting_on_user`. If you finished it, `done`. Nothing you have stopped working on may stay `in_progress`.',
  '3. At the start or resume of a session, if the panel is empty but there is open work (STATE.md, the conversation, a tracker), add those items.',
  '4. Names are 1-2 words (e.g. "OneDrive", "Invoice KNE/41") and are the key: reuse the exact name to update an item; never create a second item for the same work. Use `remove` for items that were dropped or added by mistake.',
  '5. Track pieces of work the user would recognise, not every small step. A subagent you launch does not track; you track its work on its behalf.',
].join('\n')

const shortName = (text: string): string => {
  const words = text.trim().split(/\s+/).filter(Boolean)

  return words.slice(0, 2).join(' ').slice(0, 18) || 'Task'
}

const sameName = (a: string, b: string) => a.trim().toLowerCase() === b.trim().toLowerCase()

// The module's own copy of the list. Several updates can arrive in the same
// instant, and each dispatch reads the stored value as one frozen moment, so
// changes are made here, synchronously, then written out in order.
let cache: Task[] | undefined
let writes: Promise<unknown> = Promise.resolve()

async function readTasks($: EngineInterface): Promise<Task[]> {
  if (cache) return cache
  const { value } = await $.state.get(TASKS)
  if (!cache) cache = Array.isArray(value) ? value : []

  return cache
}

// iTerm side strip: when the session runs in iTerm2 on the Mac, the list is
// also written to ~/.claude/task-panel/<session>.json and shown in a thin
// iTerm split beside the window (bin/sidebar.sh), which works at any width.
let mirrorFile: string | undefined
let itermSession: string | undefined
let settingsFile: string | undefined
let downloadsDir: string | undefined
let gotoFile: string | undefined

async function initPaths($: EngineInterface) {
  const home = await $.env.get('HOME')
  if (!home) return
  const id = await $.session.id()
  await $.process.run(['/bin/mkdir', '-p', `${home}/.claude/task-panel`])
  settingsFile = `${home}/.claude/task-panel/${id}.settings.json`
  downloadsDir = `${home}/Downloads`
  gotoFile = `${home}/.claude/task-panel/${id}.goto.json`
}

async function doneHours($: EngineInterface): Promise<number> {
  if (!settingsFile) return DEFAULT_DONE_HOURS
  try {
    const h = JSON.parse(await $.fs.read(settingsFile)).doneHours
    return typeof h === 'number' && h > 0 ? h : DEFAULT_DONE_HOURS
  } catch {
    return DEFAULT_DONE_HOURS
  }
}

async function setDoneHours($: EngineInterface, hours: number) {
  if (!settingsFile) return
  let current: Record<string, unknown> = {}
  try {
    current = JSON.parse(await $.fs.read(settingsFile))
  } catch {}
  await $.fs.write(settingsFile, JSON.stringify({ ...current, doneHours: hours }))
}

async function exportDone($: EngineInterface) {
  if (!downloadsDir) return 'No Downloads folder found.'
  const id = (await $.session.id()).slice(0, 8)
  const now = await $.clock.now()
  const d = new Date(now)
  const pad = (n: number) => String(n).padStart(2, '0')
  const stamp = `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}-${pad(d.getHours())}${pad(d.getMinutes())}`
  const when = (ms: number) => {
    const t = new Date(ms)
    return `${t.getFullYear()}-${pad(t.getMonth() + 1)}-${pad(t.getDate())} ${pad(t.getHours())}:${pad(t.getMinutes())}`
  }
  const done = (await readTasks($)).filter(t => t.state === 'green').sort((a, b) => b.updatedAt - a.updatedAt)
  const base = `${downloadsDir}/tracker-done-${stamp}-${id}`
  const md = [
    `# Completed tasks — session ${id}`,
    '',
    `_exported ${when(now)}_`,
    '',
    '| Finished | Task | Details |',
    '|---|---|---|',
    ...done.map(t => `| ${when(t.updatedAt)} | ${t.name} | ${t.detail.replace(/\|/g, '\\|').replace(/\n/g, ' ')} |`),
    ...(done.length ? [] : ['| | (none yet) | |']),
    '',
  ].join('\n')
  const q = (v: string) => `"${v.replace(/"/g, '""')}"`
  const csv = ['finished,task,details,session', ...done.map(t => [when(t.updatedAt), t.name, t.detail, id].map(q).join(','))].join('\n') + '\n'
  await $.fs.write(`${base}.md`, md)
  await $.fs.write(`${base}.csv`, csv)

  return `Saved ${done.length} completed task(s) to ${base}.md and .csv`
}

async function sidebar($: EngineInterface, action: 'open' | 'close' | 'status') {
  if (!mirrorFile || !itermSession) return 'unavailable'
  const r = await $.process.run(
    ['/bin/zsh', `${$.plugin.root}/bin/sidebar.sh`, action, itermSession, mirrorFile, '24'],
    { timeoutMs: 120000 },
  )

  return String(r.stdout ?? '').trim() || String(r.stderr ?? '').trim()
}

async function setUpMirror($: EngineInterface) {
  const iterm = await $.env.get('ITERM_SESSION_ID')
  const home = await $.env.get('HOME')
  if (!iterm || !home) return false
  const id = await $.session.id()
  mirrorFile = `${home}/.claude/task-panel/${id}.json`
  itermSession = iterm.includes(':') ? iterm.slice(iterm.indexOf(':') + 1) : iterm
  await $.fs.write(mirrorFile, JSON.stringify(await readTasks($)))

  return true
}

async function changeTasks($: EngineInterface, change: (tasks: Task[]) => Task[]) {
  await readTasks($)
  cache = change(cache ?? []).slice(-100)
  const snapshot = cache
  writes = writes.then(
    () => $.state.set(TASKS, snapshot, { lasts: 'transcript' }),
    () => $.state.set(TASKS, snapshot, { lasts: 'transcript' }),
  )
  await writes
  if (mirrorFile) await $.fs.write(mirrorFile, JSON.stringify(snapshot))
}

async function upsert($: EngineInterface, item: Omit<Task, 'updatedAt'>) {
  const now = await $.clock.now()
  await changeTasks($, tasks => {
    const at = tasks.findIndex(t => t.id === item.id)
    const fresh: Task = { ...item, updatedAt: now }

    return at === -1
      ? [...tasks, fresh]
      : tasks.map((t, i) => (i === at ? { ...t, ...fresh, detail: fresh.detail || t.detail } : t))
  })
}

async function togglePane($: EngineInterface) {
  if (mirrorFile) {
    const now = await sidebar($, 'status')
    if (now === 'open') {
      await sidebar($, 'close')

      return 'Tasks strip hidden. Type /tracker to bring it back.'
    }
    const opened = await sidebar($, 'open')

    return opened === 'open' ? 'Tasks strip shown.' : `Could not open the Tasks strip: ${opened}`
  }
  const isUp = (await $.ui.panes()).some(p => p.id === PANE && p.isShown)
  if (isUp) {
    await $.ui.close({ id: PANE })

    return 'Tasks panel hidden. Type /tracker to bring it back.'
  }
  await $.ui.open({ id: PANE, title: TITLE, columns: 24 })

  return 'Tasks panel shown.'
}

async function toggleExpanded($: EngineInterface, id: string) {
  const { value } = await $.state.get(EXPANDED)
  const list = Array.isArray(value) ? value : []
  await $.state.set(EXPANDED, list.includes(id) ? list.filter(x => x !== id) : [...list, id])
}

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    await $.command.register({
      name: 'tracker',
      description: 'Show/hide the Tasks strip · /tracker hours N (when done tasks clear) · /tracker export',
    })
    await $.tool.register({
      name: 'track',
      title: 'Update Tasks panel',
      description:
        'Add or update an item in the Tasks side panel the user sees for this session. `name` is 1-2 words and identifies the item (reuse it to update). `state`: in_progress, waiting_on_user, waiting_on_agent, done, or remove. `detail`: one or two sentences shown when the user expands the item.',
      inputSchema: {
        type: 'object',
        properties: {
          name: { type: 'string', description: '1-2 words, e.g. "OneDrive" or "Lenovo SSH"' },
          state: {
            type: 'string',
            enum: ['in_progress', 'waiting_on_user', 'waiting_on_agent', 'done', 'remove'],
          },
          detail: { type: 'string', description: 'What it is / what is needed / the evidence it is done' },
        },
        required: ['name', 'state'],
        additionalProperties: false,
      },
      isDeferred: false,
      isConcurrencySafe: true,
      whenToUse: 'Whenever a piece of work for the user starts, gets blocked on the user, is queued, or finishes.',
    })
    await initPaths($)
    if (await setUpMirror($)) {
      if ((await $.ui.panes()).some(p => p.id === PANE)) void $.ui.close({ id: PANE })
      void sidebar($, 'open')
    }
    else void $.ui.open({ id: PANE, title: TITLE, columns: 24 })

    return next(e)
  })

  on('session.end', async ($, e, next) => {
    // A reload or update unloads the mod for a moment; keep the strip up then.
    if (mirrorFile && (e as any).reason !== 'unload') await sidebar($, 'close')

    return next(e)
  })

  on('command.run', { command: 'tracker' }, async ($, e) => {
    const args = String(e.args ?? '').trim()
    const hours = /^hours\s+(\d+(?:\.\d+)?)\s*h?$/i.exec(args)
    if (hours) {
      const n = Number(hours[1])
      if (!(n > 0)) return { text: 'Give a number of hours above 0, e.g. /tracker hours 48' }
      await setDoneHours($, n)
      $.ui.invalidate('ui.render')

      return { text: `Done tasks in this session now clear after ${n} hours.` }
    }
    if (/^hours$/i.test(args)) return { text: `Done tasks in this session clear after ${await doneHours($)} hours. Change it with /tracker hours N.` }
    if (/^export$/i.test(args)) return { text: await exportDone($) }
    if (args) return { text: 'Use /tracker to show or hide the strip, /tracker hours N to set when done tasks clear, or /tracker export to save completed tasks to Downloads.' }

    return { text: await togglePane($) }
  }).catch(() => ({ text: 'The Tasks panel could not be updated.' }))

  // Jump to a task: a click in the iTerm strip writes <session>.goto.json and
  // sends F12 to this pane. Claude Code scrolls the conversation only for the
  // person's own input, which this key is, so the scroll happens here.
  on('ui.key', { component: 'Prompt' }, async ($, e: any, next) => {
    if (!(e.key === 'f12' || (e.ctrl && e.key === ']')) || !gotoFile) return next(e)
    let anchor = ''
    try {
      const goto = JSON.parse(await $.fs.read(gotoFile))
      if (Date.now() - Number(goto.at) < 10000) anchor = String(goto.anchor ?? '')
    } catch {}
    if (!anchor) return {}
    const moved: any = await $.ui.scroll({ to: { requestId: anchor }, block: 'center' })
    if (moved?.deny) $.ui.toast(`Can't jump there: ${moved.deny}`)

    return {}
  }).catch(() => ({}))

  on('prompt.compose', async ($, e, next) => {
    const composed = await next(e)

    return {
      sections: [...composed.sections, { id: 'task-panel:guidance', text: GUIDANCE, scope: 'session' as const }],
    }
  })

  on('tool.run', { tool: 'mcp__task-panel__track' }, async ($, e: any) => {
    const name = shortName(String(e.name ?? ''))
    const state = String(e.state ?? '')
    const detail = String(e.detail ?? '')
    const tasks = await readTasks($)
    const existing = tasks.find(t => sameName(t.name, name))
    if (state === 'remove') {
      await changeTasks($, list => list.filter(t => !sameName(t.name, name)))

      return { result: `Removed "${name}".` }
    }
    const color = FROM_TOOL[state]
    if (!color) return { deny: `Unknown state "${state}".` }
    await upsert($, {
      id: existing?.id ?? `a:${name.toLowerCase()}`,
      name,
      state: color,
      detail,
      source: existing?.source ?? 'agent',
      anchor: e.tool_use_id || existing?.anchor,
    })

    return { result: `"${name}" is now ${LABEL[color]}.` }
  }).catch(() => ({ deny: 'The Tasks panel could not be updated.' }))

  // Backstop: mirror Claude's built-in task list, so work shows even if `track` is never called.
  on('tool.call', { tool: 'TaskCreate' }, async ($, e: any, next) => {
    const ran: any = await next(e)
    const task = ran?.result?.task
    if (task?.id) {
      const tasks = await readTasks($)
      if (!tasks.some(t => sameName(t.name, shortName(task.subject ?? e.subject ?? '')) && t.source === 'agent')) {
        await upsert($, {
          id: `t:${task.id}`,
          name: shortName(task.subject ?? e.subject ?? ''),
          state: 'yellow',
          detail: String(task.description ?? e.description ?? ''),
          source: 'task',
          anchor: e.tool_use_id,
        })
      }
    }

    return ran
  }).catch(($, e, next) => next(e))

  on('tool.call', { tool: 'TaskUpdate' }, async ($, e: any, next) => {
    const ran: any = await next(e)
    if (ran?.result?.success) {
      const id = `t:${e.taskId}`
      const tasks = await readTasks($)
      const item = tasks.find(t => t.id === id)
      if (item) {
        if (e.status === 'deleted') await changeTasks($, list => list.filter(t => t.id !== id))
        else {
          const state: TaskState =
            e.status === 'completed' ? 'green' : e.status === 'in_progress' ? 'blue' : e.status === 'pending' ? 'yellow' : item.state
          await upsert($, {
            ...item,
            name: e.subject ? shortName(e.subject) : item.name,
            detail: e.description ?? item.detail,
            state,
            anchor: e.tool_use_id || item.anchor,
          })
        }
      }
    }

    return ran
  }).catch(($, e, next) => next(e))

  on('tool.call', { tool: 'TodoWrite' }, async ($, e: any, next) => {
    const ran = await next(e)
    const now = await $.clock.now()
    await changeTasks($, tasks => {
      const kept = tasks.filter(t => t.source !== 'todo')
      const todos: any[] = Array.isArray(e.todos) ? e.todos : []
      const mirrored: Task[] = todos
        .filter(td => !kept.some(t => sameName(t.name, shortName(td.content ?? ''))))
        .map((td, i) => ({
          id: `d:${i}:${shortName(td.content ?? '').toLowerCase()}`,
          name: shortName(td.content ?? ''),
          state: td.status === 'completed' ? 'green' : td.status === 'in_progress' ? 'blue' : 'yellow',
          detail: String(td.content ?? ''),
          source: 'todo' as const,
          anchor: e.tool_use_id,
          updatedAt: tasks.find(t => t.id === `d:${i}:${shortName(td.content ?? '').toLowerCase()}`)?.updatedAt ?? now,
        }))
      return [...kept, ...mirrored]
    })

    return ran
  }).catch(($, e, next) => next(e))

  on('ui.render', { component: 'Pane', requestId: PANE }, async ($, e) => {
    const { Box, Text, Button } = $.ui.resolve(e)
    const now = await $.clock.now()
    const ttlMs = (await doneHours($)) * 60 * 60 * 1000
    const tasks = (await readTasks($))
      .filter(t => t.state !== 'green' || now - t.updatedAt < ttlMs)
      .sort((a, b) => ORDER[a.state] - ORDER[b.state] || b.updatedAt - a.updatedAt)
    const { value: openIds } = await $.state.get(EXPANDED)
    const expanded = Array.isArray(openIds) ? openIds : []
    const counts = (['red', 'yellow', 'blue', 'green'] as const)
      .map(s => [s, tasks.filter(t => t.state === s).length] as const)
      .filter(([, n]) => n > 0)

    const age = (ms: number) => {
      const m = Math.max(0, Math.round((now - ms) / 60000))
      if (m < 60) return `${m}m ago`
      const h = Math.round(m / 60)

      return h < 48 ? `${h}h ago` : `${Math.round(h / 24)}d ago`
    }

    if (e.props.placement === 'inline') {
      return (
        <Box flexDirection="row" gap={2}>
          {counts.length === 0 && <Text dimColor>No tasks</Text>}
          {counts.map(([s, n]) => (
            <Text color={COLOR[s]}>● {n} {LABEL[s]}</Text>
          ))}
          <Text dimColor>· widen to 110+ cols for the list</Text>
        </Box>
      )
    }

    return (
      <Box flexDirection="column" gap={0}>
        {tasks.length === 0 && <Text dimColor>No tasks yet.</Text>}
        {counts.length > 0 && (
          <Box flexDirection="row" gap={1}>
            {counts.map(([s, n]) => (
              <Text color={COLOR[s]}>
                ● {n}
              </Text>
            ))}
          </Box>
        )}
        {tasks.map(t => {
          const isOpen = expanded.includes(t.id)

          return (
            <Box flexDirection="column">
              <Button key={`task-${t.id}`} plain onPress={() => toggleExpanded($, t.id)}>
                <Text>
                  <Text color={COLOR[t.state]}>● </Text>
                  <Text bold={t.state === 'red'}>{t.name}</Text>
                  <Text dimColor>{isOpen ? ' ▾' : ' ▸'}</Text>
                </Text>
              </Button>
              {isOpen && (
                <Box flexDirection="column" paddingLeft={2}>
                  <Text color={COLOR[t.state]}>{LABEL[t.state]} · {age(t.updatedAt)}</Text>
                  {t.detail ? <Text dimColor>{t.detail}</Text> : null}
                </Box>
              )}
            </Box>
          )
        })}
      </Box>
    )
  })
}
