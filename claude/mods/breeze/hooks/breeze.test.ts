import { expect, test } from 'claude-code/testing'

// Stands in for the engine: a store, and a log of theme calls.
function engine(
  on: Parameters<Parameters<typeof test>[1]>[1],
  stored?: unknown,
  undrawnReason?: string,
) {
  const store = new Map<string, unknown>()
  if (stored !== undefined) store.set('enabled', stored)
  const calls: string[] = []
  on('command.register', () => ({ value: { command: 'breeze' } }))
  on('session.start', (_, e) => ({ cwd: e.cwd }))
  on('store.get', (_, e) => ({ value: store.get(e.key) }))
  on('store.set', (_, e) => {
    store.set(e.key, e.value)
    return { value: undefined }
  })
  on('theme.set', () => {
    calls.push('set')
    return undrawnReason === undefined
      ? { value: { isDrawn: true, requestId: 't' } }
      : { value: { isDrawn: false, requestId: 't', reason: undrawnReason } }
  })
  on('theme.clear', () => {
    calls.push('clear')
    return { value: { isDrawn: false, reason: 'cleared' } }
  })
  on('ui.status', () => {
    calls.push('status')
    return { value: undefined }
  })
  on('ui.toast', () => ({ value: undefined }))
  return { store, calls }
}

const start = { cwd: '/', surface: 'desktop', isInteractive: true } as const

test('session start applies Breeze by default', async ($, on) => {
  const { calls } = engine(on)
  await $.session.start(start)
  expect(calls).toEqual(['set'])
})

test('session start pins no status line when nothing draws the theme', async ($, on) => {
  const { calls } = engine(on, undefined, 'no attached client draws themes yet')
  await $.session.start(start)
  expect(calls).toEqual(['set'])

  const reply = await $.command.run({ command: 'breeze', args: 'on' })
  expect(reply.text).toContain('no attached client draws themes yet')
})

test('session start leaves the app look when Breeze was turned off', async ($, on) => {
  const { calls } = engine(on, false)
  await $.session.start(start)
  expect(calls).toEqual([])
})

test('/breeze off clears and remembers; /breeze on brings it back', async ($, on) => {
  const { store, calls } = engine(on)
  await $.session.start(start)

  const off = await $.command.run({ command: 'breeze', args: 'off' })
  expect(off.text).toContain('off')
  expect(store.get('enabled')).toBe(false)

  const back = await $.command.run({ command: 'breeze', args: 'on' })
  expect(back.text).toBe('Breeze on.')
  expect(store.get('enabled')).toBe(true)
  expect(calls).toEqual(['set', 'clear', 'set'])
})

test('bare /breeze toggles', async ($, on) => {
  const { store, calls } = engine(on)
  await $.session.start(start)
  await $.command.run({ command: 'breeze', args: '' })
  await $.command.run({ command: 'breeze', args: '' })
  expect(calls).toEqual(['set', 'clear', 'set'])
  expect(store.get('enabled')).toBe(true)
})

test('an unknown argument shows usage and changes nothing', async ($, on) => {
  const { calls } = engine(on)
  await $.session.start(start)
  const r = await $.command.run({ command: 'breeze', args: 'blue' })
  expect(r.text).toBe('Usage: /breeze [on|off]')
  expect(calls).toEqual(['set'])
})
