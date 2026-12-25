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
import { render, screen, waitFor } from '@testing-library/react'
import { beforeEach, expect, test, vi } from 'vitest'

import { useTopNavLinks } from '@/hooks/use-top-nav-links'
import { api } from '@/lib/api'

import { Hero } from '../components/sections/hero'

function HomeEntries() {
  const docs = useTopNavLinks().find((link) => link.title === 'Docs')
  return (
    <>
      <nav aria-label='top'>
        {docs && (
          <a href={docs.href} target={docs.external ? '_blank' : undefined}>
            Docs in navigation
          </a>
        )}
      </nav>
      <Hero />
    </>
  )
}

function renderHome(status: Record<string, unknown>) {
  vi.spyOn(api, 'get').mockResolvedValue({
    data: { success: true, data: { system_name: 'Acme Hub', ...status } },
  })
  const router = createRouter({
    routeTree: createRootRoute({ component: HomeEntries }),
    history: createMemoryHistory({ initialEntries: ['/'] }),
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

beforeEach(() => localStorage.clear())

test('without a configured link the home page and the navigation open the built-in docs', async () => {
  renderHome({ docs_link: '' })

  const heroLink = (await screen.findByText('Docs')).closest('a')
  expect(heroLink).toHaveAttribute('href', '/docs')
  expect(heroLink).not.toHaveAttribute('target')
  const navLink = screen.getByRole('link', { name: 'Docs in navigation' })
  expect(navLink).toHaveAttribute('href', '/docs')
  expect(navLink).not.toHaveAttribute('target')
})

test('a configured link is opened in a new tab from both places', async () => {
  renderHome({ docs_link: 'https://docs.acme.test' })

  await waitFor(() =>
    expect(screen.getByText('Docs').closest('a')).toHaveAttribute(
      'href',
      'https://docs.acme.test'
    )
  )
  expect(screen.getByText('Docs').closest('a')).toHaveAttribute(
    'target',
    '_blank'
  )
  const navLink = screen.getByRole('link', { name: 'Docs in navigation' })
  expect(navLink).toHaveAttribute('href', 'https://docs.acme.test')
  expect(navLink).toHaveAttribute('target', '_blank')
})
