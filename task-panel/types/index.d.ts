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

declare module 'claude-code' {
  interface PluginState {
    'task-panel': {
      tasks: Task[]
      expanded: string[]
    }
  }
}
