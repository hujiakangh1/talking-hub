/*
Copyright (C) 2023-2026 QuantumNous

This program is free software: you can redistribute it and/or modify
it under the terms of the GNU Affero General Public License as
published by the Free Software Foundation, either version 3 of the
License, or (at your option) any later version.

This program is distributed in the hope that it will be useful,
but WITHOUT ANY WARRANTY; without even the implied warranty of
MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
GNU Affero General Public License for more details.

You should have received a copy of the GNU Affero General Public License
along with this program. If not, see <https://www.gnu.org/licenses/>.

For commercial licensing, please contact support@quantumnous.com
*/
import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import {
  createMemoryHistory,
  createRootRoute,
  createRoute,
  createRouter,
  Outlet,
  RouterProvider,
} from '@tanstack/react-router'
import { render, screen } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { afterEach, beforeEach, expect, test, vi } from 'vitest'

import { GeneralError } from '@/features/errors/general-error'
import { requireSignIn } from '@/lib/require-sign-in'
import { useAuthStore } from '@/stores/auth-store'

interface RefreshAnswer {
  status: number
  body?: unknown
  retryAfter?: string
}

const signedIn: RefreshAnswer = {
  status: 200,
  body: {
    success: true,
    data: {
      access_token: 'access',
      token_type: 'Bearer',
      access_expires_at: 4_000_000_000,
      user: { id: 7, username: 'alice', role: 1 },
      session: {
        sid: 'session-7',
        current: true,
        login_method: 'password',
        ip: '',
        user_agent: '',
        created_at: 1,
        last_active_at: 1,
        expires_at: 4_000_000_000,
      },
    },
  },
}

let answer: RefreshAnswer

beforeEach(() => {
  // A freshly loaded page: nothing has asked the server yet.
  useAuthStore.getState().auth.reset('idle')
  vi.spyOn(XMLHttpRequest.prototype, 'open').mockImplementation(() => undefined)
  vi.spyOn(XMLHttpRequest.prototype, 'setRequestHeader').mockImplementation(
    () => undefined
  )
  vi.spyOn(
    XMLHttpRequest.prototype,
    'getAllResponseHeaders'
  ).mockImplementation(() =>
    answer.retryAfter ? `retry-after: ${answer.retryAfter}\r\n` : ''
  )
  vi.spyOn(XMLHttpRequest.prototype, 'send').mockImplementation(function (
    this: XMLHttpRequest
  ) {
    const current = answer
    queueMicrotask(() => {
      if (current.status === 0) {
        this.dispatchEvent(new ProgressEvent('error'))
        return
      }
      const text = current.body ? JSON.stringify(current.body) : ''
      Object.defineProperties(this, {
        status: { configurable: true, value: current.status },
        response: { configurable: true, value: text },
        responseText: { configurable: true, value: text },
      })
      this.dispatchEvent(new ProgressEvent('loadend'))
    })
  })
})

afterEach(() => {
  useAuthStore.getState().auth.reset()
})

function openKeysPage() {
  const root = createRootRoute({
    component: Outlet,
    errorComponent: GeneralError,
  })
  const keys = createRoute({
    getParentRoute: () => root,
    path: '/keys',
    beforeLoad: ({ location }) => requireSignIn(location.href),
    component: () => <p>My API keys</p>,
  })
  const signIn = createRoute({
    getParentRoute: () => root,
    path: '/sign-in',
    component: () => <p>Sign-in form</p>,
  })
  const router = createRouter({
    routeTree: root.addChildren([keys, signIn]),
    history: createMemoryHistory({ initialEntries: ['/keys?page=2'] }),
  })
  render(
    <QueryClientProvider client={new QueryClient()}>
      <RouterProvider router={router} />
    </QueryClientProvider>
  )
  return router
}

test.each([
  ['rate limited', { status: 429, retryAfter: '95' }, /in 2 minutes/],
  ['restarting', { status: 502 }, /You have not been signed out/],
  ['unreachable', { status: 0 }, /You have not been signed out/],
])(
  'a protected page stays open and can be retried while the server is %s',
  async (_name, failure, explanation) => {
    answer = failure
    const router = openKeysPage()

    expect(await screen.findByText(explanation)).toBeVisible()
    expect(screen.queryByText('Sign-in form')).not.toBeInTheDocument()
    expect(router.state.location.href).toBe('/keys?page=2')

    answer = signedIn
    await userEvent.click(screen.getByRole('button', { name: 'Retry' }))
    expect(await screen.findByText('My API keys')).toBeVisible()
    expect(router.state.location.href).toBe('/keys?page=2')
  }
)

test('a rejected session goes to sign-in and remembers the page', async () => {
  answer = {
    status: 401,
    body: { success: false, code: 'AUTH_UNAUTHORIZED' },
  }
  const router = openKeysPage()

  expect(await screen.findByText('Sign-in form')).toBeVisible()
  expect(router.state.location.search).toEqual({ redirect: '/keys?page=2' })
})
