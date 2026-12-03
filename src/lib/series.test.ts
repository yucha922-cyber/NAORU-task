import { describe, expect, it } from 'vitest'
import { applyToTemplate, needsSplit, seriesTasksFrom } from './series'
import type { Task, TaskTemplate } from './types'

const tpl = (p: Partial<TaskTemplate> = {}): TaskTemplate => ({
  id: 't1', store_id: 's', title: '福利厚生申請', description: '', assignee_id: 'u1', priority: 'medium', category: 'general',
  frequency: 'monthly', interval_days: null, weekdays: [], day_of_month: 2, due_time: null, start_date: '2026-12-02', end_date: null,
  last_generated_date: '2026-12-04', active: true, assignment_mode: 'single', color_id: null, assignee_ids: [], series_id: 't1', ...p,
})

describe('needsSplit', () => {
  const today = '2026-12-03'
  it('次の未作成の回から変更するなら分割しない（設定をそのまま書き換える）', () => {
    expect(needsSplit(tpl(), '2027-01-02', today, new Set())).toBe(false)
  })
  it('その前に未作成の回が残っていれば分割する', () => {
    expect(needsSplit(tpl(), '2027-02-02', today, new Set())).toBe(true)
  })
  it('前の回が作成済み（削除済みを含む）なら分割しない', () => {
    expect(needsSplit(tpl(), '2027-02-02', today, new Set(['2027-01-02']))).toBe(false)
  })
  it('作成済みの回（今日・過去）からの変更は分割しない', () => {
    expect(needsSplit(tpl({ frequency: 'daily' }), '2026-12-03', today, new Set())).toBe(false)
    expect(needsSplit(tpl({ frequency: 'daily' }), '2026-12-05', today, new Set())).toBe(false)
    expect(needsSplit(tpl({ frequency: 'daily' }), '2026-12-06', today, new Set())).toBe(true)
  })
})

describe('applyToTemplate', () => {
  it('名前などを変え、繰り返しの規則はそのまま', () => {
    const r = applyToTemplate(tpl(), { title: '福利厚生の申請', description: '', priority: 'high', category: 'general', due_time: null, color_id: null, assignment_mode: 'everyone', assignee_id: 'u1', assignee_ids: ['u1'] })
    expect(r).toMatchObject({ title: '福利厚生の申請', priority: 'high', frequency: 'monthly', day_of_month: 2, start_date: '2026-12-02', assignee_id: null, assignee_ids: [] })
  })
})

describe('seriesTasksFrom', () => {
  it('同じシリーズの、指定日以降の大項目だけ', () => {
    const t = (id: string, template_id: string | null, occurrence_date: string | null, parent_id: string | null = null) => ({ id, template_id, occurrence_date, parent_id }) as Task
    const list = [t('a', 't1', '2026-12-02'), t('b', 't1', '2027-01-02'), t('c', 't2', '2027-02-02'), t('d', 'tx', '2027-01-02'), t('e', null, null), t('f', 't1', '2027-01-02', 'b')]
    expect(seriesTasksFrom(list, ['t1', 't2'], '2027-01-02').map((x) => x.id)).toEqual(['b', 'c'])
  })
})
