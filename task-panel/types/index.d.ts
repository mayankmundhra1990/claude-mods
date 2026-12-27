export type TaskState = 'red' | 'yellow' | 'blue' | 'green'

export type Task = {
  id: string
  name: string
  state: TaskState
  detail: string
  source: 'agent' | 'todo' | 'task'
  updatedAt: number
}

declare module 'claude-code' {
  interface PluginState {
    'task-panel': {
      tasks: Task[]
      expanded: string[]
    }
  }
}
