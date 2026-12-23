import type { Register, ThemeSetArgs } from 'claude-code'

import { makeColors } from './make-colors.js'

// KDE Breeze Dark, as customized in ~/dotfiles/ghostty/config.ghostty
// (the single source of truth herdr and cmux follow) and
// ~/dotfiles/opencode/themes/breeze.json.
const { theme, problems } = makeColors({
  label: 'Breeze Dark',
  only: 'dark',
  roles: {
    accent: '#3daee9', //  palette 12, herdr accent
    danger: '#ed7366', //  palette 1, the customized red
    success: '#11d116', // palette 2
    warning: '#fdbc4b', // palette 11
    pro: '#9b59b6', //     palette 5
  },
  dark: {
    gray: {
      anchors: {
        'surface-0': '#31363b', // Ghostty background
        // Kept tight to the page: a lighter surface-3 (e.g. opencode's
        // bgRaised #3b4045) fails Desktop's contrast floor and paints nothing.
        'surface-1': '#33383d',
        'surface-2': '#363b40',
        'surface-3': '#383d42',
        'text-primary': '#eff0f1', // Ghostty foreground
        'text-secondary': '#bdc3c7', // opencode fgMuted
        'text-muted': '#9da9ad', // herdr idle/dim text
      },
    },
    git: {
      added: '#1cdc9a',
      removed: '#ed7366',
      modified: '#f67400',
      merged: '#9b59b6',
      conflicting: '#ea3b24',
    },
  },
})

const LOOK: ThemeSetArgs = { colors: theme }

// $.store survives restarts, so /breeze off stays off wherever this mod loads.
const KEY = 'enabled'

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    await $.command.register({
      name: 'breeze',
      description: 'Breeze Dark theme: /breeze on, /breeze off, or /breeze to toggle.',
    })

    const unpainted = problems.find(line => line.startsWith("Desktop won't paint"))
    if (unpainted !== undefined) {
      $.ui.toast(unpainted)
    }

    // Set quietly: with no desktop or mobile client attached the theme still
    // stands and draws when one attaches, so there is nothing worth pinning to
    // the status line. /breeze on reports it when asked.
    if ((await $.store.get(KEY)) !== false) {
      await $.theme.set(LOOK)
    }

    return next(e)
  })

  on('command.run', { command: 'breeze' }, async ($, e) => {
    const arg = e.args.trim().toLowerCase()
    const isOn = (await $.store.get(KEY)) !== false

    let want: boolean
    if (arg === 'on') {
      want = true
    } else if (arg === 'off') {
      want = false
    } else if (arg === '' || arg === 'toggle') {
      want = !isOn
    } else {
      return { text: 'Usage: /breeze [on|off]' }
    }

    await $.store.set(KEY, want)

    if (!want) {
      await $.theme.clear()
      return { text: 'Breeze off: back to the app’s own look.' }
    }

    const set = await $.theme.set(LOOK)
    return {
      text: set.isDrawn ? 'Breeze on.' : `Breeze on, but nothing draws it here: ${set.reason}`,
    }
  })
}
