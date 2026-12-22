import { QueryClient, QueryObserver } from '@tanstack/react-query'
import { describe, expect, it } from 'vitest'
import { clearPrivateQueries } from './auth-cache'

describe('authentication cache cleanup', () => {
  it('keeps an in-flight public detail query subscribed through session restoration', async () => {
    const queries = new QueryClient({ defaultOptions: { queries: { retry: false } } })
    let finish!: (value: string[]) => void
    const observer = new QueryObserver(queries, {
      queryKey: ['public-catalog', 'doctors'],
      queryFn: () => new Promise<string[]>((resolve) => { finish = resolve }),
    })
    const unsubscribe = observer.subscribe(() => {})
    const pending = queries.getQueryCache().find({ queryKey: ['public-catalog', 'doctors'] })!
    const completed = pending.promise
    clearPrivateQueries(queries)
    finish(['doctor'])
    await completed
    expect(observer.getCurrentResult().status).toBe('success')
    expect(observer.getCurrentResult().data).toEqual(['doctor'])
    unsubscribe()
    queries.clear()
  })

  it('removes patient data and cancels private requests without losing public data', async () => {
    const queries = new QueryClient()
    queries.setQueryData(['public-catalog', 'branches'], ['main'])
    queries.setQueryData(['user', 'records', 'previous-patient'], ['private-record'])
    let signal: AbortSignal | undefined
    const pending = queries.fetchQuery({ queryKey: ['user', 'profiles'], queryFn: (context) => {
      signal = context.signal
      return new Promise(() => {})
    } }).catch(() => undefined)
    clearPrivateQueries(queries)
    await pending
    expect(signal?.aborted).toBe(true)
    expect(queries.getQueryCache().getAll().map((query) => query.queryKey)).toEqual([['public-catalog', 'branches']])
    expect(queries.getQueryData(['public-catalog', 'branches'])).toEqual(['main'])
    queries.clear()
  })
})
