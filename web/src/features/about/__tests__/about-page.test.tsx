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
  createRouter,
  RouterProvider,
} from '@tanstack/react-router'
import { render, screen, waitFor, within } from '@testing-library/react'
import { beforeEach, expect, test, vi } from 'vitest'

import { api } from '@/lib/api'
import { ROLE } from '@/lib/roles'
import { useAuthStore, type AuthUser } from '@/stores/auth-store'
import { useSystemConfigStore } from '@/stores/system-config-store'

import { About } from '..'

type Backend = {
  about?: string
  status?: Record<string, unknown>
  pricing?: unknown
}

const pricing = {
  success: true,
  data: [
    { model_name: 'deepseek-a', vendor_id: 1 },
    { model_name: 'gpt-a', vendor_id: 2 },
    { model_name: 'gpt-b', vendor_id: 2 },
    { model_name: 'unassigned' },
  ],
  vendors: [
    { id: 1, name: 'DeepSeek' },
    { id: 2, name: 'OpenAI' },
    { id: 3, name: 'No Models Inc' },
  ],
}

function mockBackend(backend: Backend) {
  return vi.spyOn(api, 'get').mockImplementation(async (url: string) => {
    if (url === '/api/about') {
      return { data: { success: true, data: backend.about ?? '' } }
    }
    if (url === '/api/status') {
      return {
        data: {
          success: true,
          data: {
            system_name: 'Acme Hub',
            server_address: 'https://api.acme.test',
            ...backend.status,
          },
        },
      }
    }
    if (url === '/api/pricing') {
      return { data: backend.pricing ?? pricing }
    }
    return { data: { success: true, data: '' } }
  })
}

function renderAbout() {
  const client = new QueryClient({
    defaultOptions: { queries: { retry: false } },
  })
  const router = createRouter({
    routeTree: createRootRoute({ component: About }),
    history: createMemoryHistory({ initialEntries: ['/'] }),
  })
  render(
    <QueryClientProvider client={client}>
      <RouterProvider router={router} />
    </QueryClientProvider>
  )
}

const pageTitle = () => screen.findByRole('heading', { level: 1 })
const region = (name: string) => screen.queryByRole('region', { name })

beforeEach(() => {
  localStorage.clear()
  useAuthStore.getState().auth.setUser(null)
  useSystemConfigStore.setState(useSystemConfigStore.getInitialState(), true)
})

test('without custom content the page introduces the site and its API address', async () => {
  mockBackend({})
  renderAbout()

  await pageTitle()
  expect(screen.getByText('https://api.acme.test/v1')).toBeInTheDocument()
  expect(
    screen.getByRole('button', { name: 'Copy base URL' })
  ).toBeInTheDocument()
  expect(screen.getByRole('link', { name: 'Browse models' })).toHaveAttribute(
    'href',
    '/pricing'
  )
})

test('custom about content replaces the built-in page', async () => {
  mockBackend({ about: '# Our own story' })
  renderAbout()

  expect(await screen.findByText('Our own story')).toBeInTheDocument()
  expect(region('How to connect')).not.toBeInTheDocument()
})

test('providers are listed by number of models and empty providers are left out', async () => {
  mockBackend({})
  renderAbout()

  const providers = await screen.findByRole('region', {
    name: 'Model providers',
  })
  await waitFor(() =>
    expect(
      within(providers)
        .getAllByRole('listitem')
        .map((item) => item.textContent)
    ).toEqual([
      expect.stringMatching(/OpenAI\s*2$/),
      expect.stringMatching(/DeepSeek\s*1$/),
    ])
  )
})

test.each([
  ['disabled', { enabled: false, requireAuth: false }],
  ['limited to signed-in users', { enabled: true, requireAuth: true }],
])(
  'a visitor sees no provider list and no request is made when the model square is %s',
  async (_label, access) => {
    const get = mockBackend({
      status: { HeaderNavModules: JSON.stringify({ pricing: access }) },
    })
    renderAbout()

    await pageTitle()
    expect(region('Model providers')).not.toBeInTheDocument()
    expect(get.mock.calls.map(([url]) => url)).not.toContain('/api/pricing')
  }
)

test('the provider list disappears when model data cannot be loaded', async () => {
  mockBackend({ pricing: { success: false, message: 'unavailable' } })
  renderAbout()

  await pageTitle()
  await waitFor(() => expect(region('Model providers')).not.toBeInTheDocument())
})

test('buttons follow the navigation settings', async () => {
  mockBackend({
    status: {
      docs_link: 'https://docs.acme.test',
      HeaderNavModules: JSON.stringify({
        pricing: { enabled: false },
        docs: true,
      }),
    },
  })
  renderAbout()

  await pageTitle()
  expect(screen.getByRole('link', { name: 'Read the docs' })).toHaveAttribute(
    'href',
    'https://docs.acme.test'
  )
  expect(
    screen.queryByRole('link', { name: 'Browse models' })
  ).not.toBeInTheDocument()
})

test('without a configured link the docs button opens the built-in docs', async () => {
  mockBackend({ status: { docs_link: '' } })
  renderAbout()

  await pageTitle()
  const docs = screen.getByRole('link', { name: 'Read the docs' })
  expect(docs).toHaveAttribute('href', '/docs')
  expect(docs).not.toHaveAttribute('target')
})

test('contact details are shown when configured', async () => {
  mockBackend({
    status: { company_name: 'Acme Ltd.', contact_email: 'help@acme.test' },
  })
  renderAbout()

  const contact = await screen.findByRole('region', { name: 'Contact us' })
  expect(within(contact).getByText('Acme Ltd.')).toBeInTheDocument()
  expect(
    within(contact).getByRole('link', { name: 'help@acme.test' })
  ).toHaveAttribute('href', 'mailto:help@acme.test')
})

test('the contact section is hidden when neither detail is configured', async () => {
  mockBackend({ status: { company_name: ' ', contact_email: '' } })
  renderAbout()

  await pageTitle()
  expect(region('Contact us')).not.toBeInTheDocument()
})

test('project attribution and license are always present', async () => {
  mockBackend({})
  renderAbout()

  const notice = await screen.findByRole('region', {
    name: 'Open-source notice',
  })
  for (const [name, href] of [
    ['NewAPI', 'https://github.com/QuantumNous/new-api'],
    ['QuantumNous', 'https://github.com/QuantumNous'],
    ['One API', 'https://github.com/songquanpeng/one-api'],
    ['JustSong', 'https://github.com/songquanpeng'],
    [
      'AGPL v3.0 License',
      'https://github.com/QuantumNous/new-api/blob/main/LICENSE',
    ],
  ]) {
    expect(within(notice).getByRole('link', { name })).toHaveAttribute(
      'href',
      href
    )
  }
})

test.each([
  ['a super admin', ROLE.SUPER_ADMIN, true],
  ['an admin without access to system settings', ROLE.ADMIN, false],
])('%s sees the settings hint: %s', async (_label, role, visible) => {
  useAuthStore
    .getState()
    .auth.setUser({ id: 1, username: 'root', role } as AuthUser)
  mockBackend({})
  renderAbout()

  await pageTitle()
  expect(screen.queryAllByRole('link', { name: 'Open settings' })).toHaveLength(
    visible ? 1 : 0
  )
})
