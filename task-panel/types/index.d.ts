export type TaskState = 'red' | 'yellow' | 'blue' | 'green'

export type Task = {
  id: string
  name: string
  state: TaskState
  detail: string
  source: 'agent' | 'todo' | 'task'
  updatedAt: number
  /** tool_use_id of the call that last changed it: where to jump in the transcript */
  anchor?: string
}

/** ~/.claude/task-panel/<session>.status.json: a public interface, keep the names. */
export type SessionStatus = {
  v: 1
  session: string
  name: string
  cwd: string
  iterm: string | null
  pid: number | null
  turn: 'running' | 'idle'
  turnSince: number
  lastActivity: number
  prompt: null | 'permission' | 'question'
  error: null | string
  updatedAt: number
  ended?: true
}

declare module 'claude-code' {
  interface PluginState {
    'task-panel': {
      tasks: Task[]
      expanded: string[]
    }
  }
}
