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
import { act, render, screen, waitFor } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { afterEach, beforeEach, expect, test, vi } from 'vitest'

import { api } from '@/lib/api'
import { useAuthStore } from '@/stores/auth-store'

import { Playground } from '..'
import { API_ENDPOINTS, STORAGE_KEYS } from '../constants'

const USER_ID = 7

function saveStoredConfig(config: Record<string, unknown>) {
  localStorage.setItem(
    `${STORAGE_KEYS.CONFIG}:${USER_ID}`,
    JSON.stringify({ version: 1, data: { stream: false, ...config } })
  )
}

function mockServer(models: Promise<string[]> | string[]) {
  vi.spyOn(api, 'get').mockImplementation(async (url) => {
    if (url === API_ENDPOINTS.USER_MODELS) {
      return { data: { success: true, data: await models } }
    }
    return {
      data: { success: true, data: { default: { desc: '', ratio: 1 } } },
    }
  })
  return vi.spyOn(api, 'post').mockResolvedValue({
    data: {
      choices: [{ message: { role: 'assistant', content: 'Model reply' } }],
    },
  })
}

function renderPlayground() {
  const client = new QueryClient({
    defaultOptions: { queries: { retry: false } },
  })
  return render(
    <QueryClientProvider client={client}>
      <Playground />
    </QueryClientProvider>
  )
}

beforeEach(() => {
  localStorage.clear()
  useAuthStore.setState((state) => ({
    auth: {
      ...state.auth,
      user: { id: USER_ID, username: 'tester', role: 1 },
    },
  }))
  saveStoredConfig({})
})

afterEach(() => {
  useAuthStore.setState((state) => ({ auth: { ...state.auth, user: null } }))
  localStorage.clear()
})

test('starter prompts wait for the model list, then send an available GLM model', async () => {
  const user = userEvent.setup()
  let resolveModels: (models: string[]) => void = () => undefined
  const post = mockServer(
    new Promise<string[]>((resolve) => {
      resolveModels = resolve
    })
  )
  renderPlayground()

  const prompt = await screen.findByRole('button', { name: 'Analyze data' })
  await user.click(prompt)
  expect(post).not.toHaveBeenCalled()
  expect(prompt).toBeDisabled()

  await act(async () => resolveModels(['deepseek-chat', 'glm-5']))
  await waitFor(() => expect(prompt).toBeEnabled())
  await user.click(prompt)

  expect(await screen.findByText('Model reply')).toBeInTheDocument()
  expect(post).toHaveBeenCalledTimes(1)
  expect(post.mock.calls[0][1]).toMatchObject({ model: 'glm-5' })
})

test('pressing Enter without an available model keeps the text and sends nothing', async () => {
  const user = userEvent.setup()
  const post = mockServer([])
  renderPlayground()
  await screen.findByRole('button', { name: 'Analyze data' })

  const input = screen.getByRole('textbox')
  await user.type(input, 'hello{Enter}')

  expect(post).not.toHaveBeenCalled()
  expect(input).toHaveValue('hello')
})

test('retrying a failed message without an available model keeps the conversation', async () => {
  const user = userEvent.setup()
  localStorage.setItem(
    `${STORAGE_KEYS.MESSAGES}:${USER_ID}`,
    JSON.stringify({
      version: 1,
      data: [
        {
          key: 'user-1',
          from: 'user',
          versions: [{ id: 'v1', content: 'Question' }],
        },
        {
          key: 'assistant-1',
          from: 'assistant',
          versions: [{ id: 'v2', content: 'Old failure' }],
          status: 'error',
        },
      ],
    })
  )
  const post = mockServer([])
  renderPlayground()

  await user.click(await screen.findByRole('button', { name: 'Retry' }))

  expect(post).not.toHaveBeenCalled()
  expect(screen.getByText('Old failure')).toBeInTheDocument()
})
