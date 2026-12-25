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
import { expect, test } from 'vitest'

import { getApiBaseUrl } from '../lib/api-base-url'

const origin = 'https://hub.example.com'

test('a configured server address becomes the base URL without duplicate slashes', () => {
  expect(getApiBaseUrl(' https://api.example.com/ ', origin)).toBe(
    'https://api.example.com/v1'
  )
})

test.each([undefined, '', '   '])(
  'a missing server address (%j) falls back to the current origin',
  (address) => {
    expect(getApiBaseUrl(address, origin)).toBe('https://hub.example.com/v1')
  }
)

test.each(['http://localhost:3000', 'http://127.0.0.1:3000'])(
  'the unchanged local default %s is not shown to remote visitors',
  (address) => {
    expect(getApiBaseUrl(address, origin)).toBe('https://hub.example.com/v1')
  }
)

test('a local server address is kept when the site itself is opened locally', () => {
  expect(getApiBaseUrl('http://localhost:3000', 'http://localhost:5173')).toBe(
    'http://localhost:3000/v1'
  )
})
