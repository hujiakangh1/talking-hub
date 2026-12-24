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
import { QueryClientProvider } from '@tanstack/react-query'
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
import { MessageSquare } from 'lucide-react'
import { toast } from 'sonner'
import { afterEach, beforeEach, expect, test, vi } from 'vitest'

import { SidebarProvider } from '@/components/ui/sidebar'
import { Toaster } from '@/components/ui/sonner'
import { api } from '@/lib/api'
import { createAppQueryClient } from '@/lib/query-client'
import { STATUS_QUERY_KEY } from '@/lib/status-query'
import { Route as ChatRoute } from '@/routes/_authenticated/chat/$chatId'
import { useAuthStore } from '@/stores/auth-store'

import { ChatPresetsItem } from '../chat-presets-item'

const SERVER_ADDRESS = 'https://gateway.example.com'

function mockApiKeys(items: { id: number; status: number }[]) {
  vi.spyOn(api, 'get').mockImplementation(async (url) => {
    if (url.startsWith('/api/token/')) {
      return { data: { success: true, data: { items } } }
    }
    return { data: { success: true, data: ['glm-5'] } }
  })
  vi.spyOn(api, 'post').mockResolvedValue({
    data: { success: true, data: { key: 'test-only' } },
  })
}

async function renderSidebar(initialPath = '/') {
  const client = createAppQueryClient()
  client.setQueryData(STATUS_QUERY_KEY, {
    server_address: SERVER_ADDRESS,
    chats: [
      { 'Cherry Studio': 'cherrystudio://providers?data={cherryConfig}' },
      { 'CC Switch': 'ccswitch' },
      { 'Web Chat': 'https://chat.example.com/?key={key}' },
    ],
  })
  const root = createRootRoute({
    component: () => (
      <SidebarProvider>
        <ChatPresetsItem
          item={{ title: 'Chat', type: 'chat-presets', icon: MessageSquare }}
        />
        <Outlet />
        <Toaster />
      </SidebarProvider>
    ),
  })
  const authenticated = createRoute({
    getParentRoute: () => root,
    id: '_authenticated',
  })
  const router = createRouter({
    routeTree: root.addChildren([
      createRoute({ getParentRoute: () => root, path: '/' }),
      createRoute({
        getParentRoute: () => root,
        path: '/keys',
        component: () => <h1>API key page</h1>,
      }),
      authenticated.addChildren([
        createRoute({
          getParentRoute: () => authenticated,
          path: '/chat/$chatId',
          component: ChatRoute.options.component,
        }),
      ]),
    ]),
    history: createMemoryHistory({ initialEntries: [initialPath] }),
  })
  await router.load()
  render(
    <QueryClientProvider client={client}>
      <RouterProvider router={router} />
    </QueryClientProvider>
  )
}

beforeEach(() => {
  useAuthStore.setState((state) => ({
    auth: { ...state.auth, user: { id: 7, username: 'tester', role: 1 } },
  }))
  vi.spyOn(window, 'open').mockReturnValue(null)
  // jsdom has no pointer capture; toasts call it when their action is pressed.
  Object.defineProperty(HTMLElement.prototype, 'setPointerCapture', {
    configurable: true,
    value: () => undefined,
  })
})

afterEach(() => {
  toast.dismiss()
  Reflect.deleteProperty(HTMLElement.prototype, 'setPointerCapture')
  useAuthStore.setState((state) => ({ auth: { ...state.auth, user: null } }))
})

test.each(['Cherry Studio', 'CC Switch'])(
  'opening %s without an enabled API key offers a way to the API key page',
  async (name) => {
    const user = userEvent.setup()
    mockApiKeys([{ id: 1, status: 2 }])
    await renderSidebar()

    await user.click(await screen.findByRole('button', { name: 'Chat' }))
    await user.click(await screen.findByText(name))
    await user.click(
      await screen.findByRole('button', { name: 'Go to API Keys' })
    )

    expect(
      await screen.findByRole('heading', { name: 'API key page' })
    ).toBeVisible()
    expect(window.open).not.toHaveBeenCalled()
  }
)

test('opening CC Switch with an enabled API key shows the import dialog', async () => {
  const user = userEvent.setup()
  mockApiKeys([{ id: 1, status: 1 }])
  await renderSidebar()

  await user.click(await screen.findByRole('button', { name: 'Chat' }))
  await user.click(await screen.findByText('CC Switch'))

  expect(
    await screen.findByRole('dialog', { name: 'Import to CC Switch' })
  ).toBeVisible()
  expect(window.open).not.toHaveBeenCalled()
})

test('opening an external client with an enabled API key launches its link', async () => {
  const user = userEvent.setup()
  mockApiKeys([{ id: 1, status: 1 }])
  await renderSidebar()

  await user.click(await screen.findByRole('button', { name: 'Chat' }))
  await user.click(await screen.findByText('Cherry Studio'))

  await vi.waitFor(() => expect(window.open).toHaveBeenCalledOnce())
  const url = new URL(String(vi.mocked(window.open).mock.calls[0][0]))
  expect(JSON.parse(atob(url.searchParams.get('data') ?? ''))).toEqual({
    id: 'new-api',
    baseUrl: SERVER_ADDRESS,
    apiKey: 'sk-test-only',
  })
})

test('a web chat without an enabled API key links to the API key page at once', async () => {
  mockApiKeys([])
  await renderSidebar('/chat/2')

  // Shorter than the first retry delay: a missing key must not be retried.
  const link = await screen.findByRole(
    'button',
    { name: 'Go to API Keys' },
    { timeout: 900 }
  )
  expect(link).toHaveAttribute('href', '/keys')
})
