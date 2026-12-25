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
import { render, screen, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { beforeEach, expect, test, vi } from 'vitest'

import { api } from '@/lib/api'

import { Docs } from '..'
import { getDocsSectionPath, type DocsSectionId } from '../sections'

const CHERRY_PRESET = {
  'Cherry Studio': 'cherrystudio://import?{cherryConfig}',
}

function renderDocs(
  section: DocsSectionId,
  status: Record<string, unknown> = {}
) {
  vi.spyOn(api, 'get').mockImplementation(async (url: string) => {
    if (url !== '/api/status') return { data: { success: true, data: '' } }
    return {
      data: {
        success: true,
        data: {
          system_name: 'Acme Hub',
          server_address: 'https://api.acme.test',
          chats: [CHERRY_PRESET],
          ...status,
        },
      },
    }
  })
  const router = createRouter({
    routeTree: createRootRoute({ component: () => <Docs section={section} /> }),
    history: createMemoryHistory({
      initialEntries: [getDocsSectionPath(section)],
    }),
  })
  render(
    <QueryClientProvider
      client={
        new QueryClient({ defaultOptions: { queries: { retry: false } } })
      }
    >
      <RouterProvider router={router} />
    </QueryClientProvider>
  )
}

const pageTitle = (name: string) =>
  screen.findByRole('heading', { level: 1, name })
const main = () => within(screen.getByRole('main'))

beforeEach(() => localStorage.clear())

test('the contents list links to every page and marks the open one', async () => {
  renderDocs('billing')
  await pageTitle('Billing and usage')

  const contents = within(
    screen.getAllByRole('navigation', { name: 'Table of contents' })[0]
  )
  expect(
    contents.getAllByRole('link').map((link) => link.getAttribute('href'))
  ).toEqual([
    '/docs',
    '/docs/tools',
    '/docs/api',
    '/docs/billing',
    '/docs/errors',
  ])
  expect(
    contents.getByRole('link', { name: 'Billing and usage' })
  ).toHaveAttribute('aria-current', 'page')
  expect(
    contents.getByRole('link', { name: 'Quick start' })
  ).not.toHaveAttribute('aria-current')
})

test('on small screens the contents list opens from a button', async () => {
  const user = userEvent.setup()
  renderDocs('billing')
  await pageTitle('Billing and usage')

  const toggle = screen.getByRole('button', { name: /Table of contents/ })
  expect(toggle).toHaveAttribute('aria-expanded', 'false')
  await user.click(toggle)
  expect(toggle).toHaveAttribute('aria-expanded', 'true')
})

test('the first request uses the address of this site and a placeholder key', async () => {
  const user = userEvent.setup()
  renderDocs('quick-start')
  await pageTitle('Quick start')

  expect(
    await screen.findByRole('textbox', { name: 'cURL' })
  ).toHaveTextContent('https://api.acme.test/v1/chat/completions')
  await user.click(screen.getByRole('tab', { name: 'Python' }))
  const python = await screen.findByRole('textbox', { name: 'Python' })
  expect(python).toHaveTextContent('base_url="https://api.acme.test/v1"')
  expect(python).toHaveTextContent('YOUR_API_KEY')
})

test('visitors are sent to sign-in instead of sign-up when registration is closed', async () => {
  renderDocs('quick-start', { register_enabled: false })
  await pageTitle('Quick start')

  expect(await main().findByRole('link', { name: 'Sign in' })).toHaveAttribute(
    'href',
    '/sign-in'
  )
  expect(
    main().queryByRole('link', { name: 'Sign up' })
  ).not.toBeInTheDocument()
})

test('Claude and Gemini examples use the site address without /v1', async () => {
  const user = userEvent.setup()
  renderDocs('api')
  await pageTitle('API examples')

  for (const [format, baseUrl] of [
    ['Claude format', 'base_url="https://api.acme.test"'],
    ['Gemini format', '"base_url": "https://api.acme.test"'],
  ]) {
    const region = within(screen.getByRole('region', { name: format }))
    await user.click(region.getByRole('tab', { name: 'Python' }))
    expect(
      await region.findByRole('textbox', { name: 'Python' })
    ).toHaveTextContent(baseUrl)
  }
})

test('one-click setup for Cherry Studio is described only when the site offers it', async () => {
  renderDocs('tools', { chats: [] })
  await pageTitle('Connect your tools')

  const cherry = screen.getByRole('region', { name: 'Cherry Studio' })
  expect(cherry).not.toHaveTextContent('filled in for you')
  expect(cherry).toHaveTextContent('https://api.acme.test')
})

test('the model square is not mentioned when it is turned off', async () => {
  renderDocs('api', {
    HeaderNavModules: JSON.stringify({ pricing: { enabled: false } }),
  })
  await pageTitle('API examples')

  await vi.waitFor(() =>
    expect(
      main().queryByRole('link', { name: /Model Square/ })
    ).not.toBeInTheDocument()
  )
  expect(main().queryByText(/Model Square/)).not.toBeInTheDocument()
})

test('the error page shows the contact address only when one is configured', async () => {
  renderDocs('errors', { contact_email: 'help@acme.test' })
  await pageTitle('Common errors')

  expect(
    await main().findByRole('link', { name: 'help@acme.test' })
  ).toHaveAttribute('href', 'mailto:help@acme.test')
})

test('every page credits the upstream project', async () => {
  renderDocs('errors')
  await pageTitle('Common errors')

  expect(main().getByRole('link', { name: 'New API' })).toHaveAttribute(
    'href',
    'https://github.com/QuantumNous/new-api'
  )
  expect(
    main().getByRole('link', { name: 'New API documentation' })
  ).toHaveAttribute('href', 'https://docs.newapi.pro')
})
