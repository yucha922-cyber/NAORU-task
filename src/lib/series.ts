/**
 * 繰り返しタスクの「この回だけ / これ以降すべて」の編集。
 * 繰り返し設定（テンプレート）は途中で分割でき、分割した設定どうしは series_id でつながる。
 */
import { addDays } from './dates'
import { occursOn } from './recurrence'
import type { Task, TaskInput, TaskTemplate, TemplateInput } from './types'

export const seriesOf = (t: Pick<TaskTemplate, 'id' | 'series_id'>) => t.series_id ?? t.id

/** 同じシリーズの設定（分割前・分割後を含む） */
export const seriesTemplates = (all: TaskTemplate[], tpl: TaskTemplate) => all.filter((x) => seriesOf(x) === seriesOf(tpl))

/** その日の回を担当する設定 */
export function templateFor(all: TaskTemplate[], series: string, date: string): TaskTemplate | undefined {
  return all.find((x) => x.active && seriesOf(x) === series && occursOn(x, date))
}

/** テンプレートから保存用の項目だけを取り出す */
export function templateInput(t: TaskTemplate): TemplateInput {
  return {
    title: t.title, description: t.description, assignee_id: t.assignee_id, priority: t.priority, category: t.category,
    frequency: t.frequency, interval_days: t.interval_days, weekdays: t.weekdays, day_of_month: t.day_of_month,
    due_time: t.due_time, start_date: t.start_date, end_date: t.end_date, active: t.active,
    assignment_mode: t.assignment_mode, color_id: t.color_id, assignee_ids: t.assignee_ids ?? [],
  }
}

/** 「これ以降すべて」で各回に反映する項目（日付・作業時間・小項目はその回だけのもの） */
export type SeriesFields = Pick<TaskInput, 'title' | 'description' | 'priority' | 'category' | 'due_time' | 'color_id' | 'assignment_mode' | 'assignee_id'> & { assignee_ids: string[] }

export function applyToTemplate(t: TaskTemplate, f: SeriesFields): TemplateInput {
  return {
    ...templateInput(t), title: f.title, description: f.description, priority: f.priority, category: f.category, due_time: f.due_time,
    color_id: f.color_id, assignment_mode: f.assignment_mode,
    assignee_id: f.assignment_mode === 'single' ? f.assignee_id : null,
    assignee_ids: f.assignment_mode === 'group' ? f.assignee_ids : [],
  }
}

export const taskPatch = (f: SeriesFields): Partial<TaskInput> => ({
  title: f.title, description: f.description, priority: f.priority, category: f.category, due_time: f.due_time, color_id: f.color_id,
  assignment_mode: f.assignment_mode, assignee_id: f.assignment_mode === 'single' ? f.assignee_id : null,
})

/**
 * from より前に、まだタスクになっていない回が残っているか。
 * 残っていれば設定をその場で書き換えるとそれらの回まで変わるため、from で分割する。
 * existing: 作成済み（削除済みを含む）の回の日付
 */
export function needsSplit(t: TaskTemplate, from: string, today: string, existing: Set<string>): boolean {
  if (from <= t.start_date) return false
  let d = [t.start_date, t.last_generated_date ? addDays(t.last_generated_date, 1) : '', today].sort().at(-1)!
  for (; d < from; d = addDays(d, 1)) {
    if (t.end_date && d > t.end_date) return false
    if (occursOn(t, d) && !existing.has(d)) return true
  }
  return false
}

/** シリーズで作成済みの、from 以降の回のタスク（大項目のみ） */
export function seriesTasksFrom(tasks: Task[], templateIds: string[], from: string): Task[] {
  return tasks.filter((t) => !t.parent_id && t.template_id && templateIds.includes(t.template_id) && !!t.occurrence_date && t.occurrence_date >= from)
}
