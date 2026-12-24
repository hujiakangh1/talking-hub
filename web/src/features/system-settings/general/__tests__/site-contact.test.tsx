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
import userEvent from '@testing-library/user-event'
import { useState } from 'react'
import { beforeEach, expect, test, vi } from 'vitest'

import { api } from '@/lib/api'

import { SettingsPageProvider } from '../../components/settings-page-context'
import { SystemInfoSection } from '../system-info-section'

function Fixture() {
  const [container, setContainer] = useState<HTMLDivElement | null>(null)
  return (
    <>
      <div ref={setContainer} />
      <SettingsPageProvider actionsContainer={container}>
        <SystemInfoSection
          defaultValues={{
            SystemName: 'Acme Hub',
            TaskPublicAddress: '',
            general_setting: {
              docs_link: '',
              company_name: '',
              contact_email: '',
            },
            legal: {},
          }}
        />
      </SettingsPageProvider>
    </>
  )
}

async function renderSettings() {
  const router = createRouter({
    routeTree: createRootRoute({ component: Fixture }),
    history: createMemoryHistory({ initialEntries: ['/'] }),
  })
  render(
    <QueryClientProvider client={new QueryClient()}>
      <RouterProvider router={router} />
    </QueryClientProvider>
  )
  return screen.findByRole('textbox', { name: 'Contact email' })
}

beforeEach(() => {
  vi.spyOn(api, 'put').mockResolvedValue({ data: { success: true } })
})

test('company name and contact email are saved without surrounding spaces', async () => {
  const user = userEvent.setup()
  const email = await renderSettings()

  await user.type(
    screen.getByRole('textbox', { name: 'Company name' }),
    ' Acme Ltd. '
  )
  await user.type(email, ' help@acme.test ')
  await user.click(screen.getByRole('button', { name: 'Save Changes' }))

  await waitFor(() => expect(api.put).toHaveBeenCalledTimes(2))
  expect(api.put).toHaveBeenCalledWith('/api/option/', {
    key: 'general_setting.company_name',
    value: 'Acme Ltd.',
  })
  expect(api.put).toHaveBeenCalledWith('/api/option/', {
    key: 'general_setting.contact_email',
    value: 'help@acme.test',
  })
})

test('an invalid contact email shows a field error and is not saved', async () => {
  const user = userEvent.setup()
  const email = await renderSettings()

  await user.type(email, 'not-an-email')
  await user.click(screen.getByRole('button', { name: 'Save Changes' }))

  await waitFor(() => expect(email).toHaveAttribute('aria-invalid', 'true'))
  expect(
    screen.getByText('Please enter a valid email address')
  ).toBeInTheDocument()
  expect(api.put).not.toHaveBeenCalled()
})
