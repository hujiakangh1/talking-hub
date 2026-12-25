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

import { resolveDocsLink } from '../docs-link'

test.each([undefined, null, '', '   '])(
  'without a configured link (%j) the built-in docs are used',
  (value) => {
    expect(resolveDocsLink(value)).toEqual({ href: '/docs', external: false })
  }
)

test('a configured address on another site opens as an external link', () => {
  expect(resolveDocsLink(' https://docs.acme.test ')).toEqual({
    href: 'https://docs.acme.test',
    external: true,
  })
})

test('a configured path on this site opens inside the app', () => {
  expect(resolveDocsLink('/about')).toEqual({
    href: '/about',
    external: false,
  })
})

test('a protocol-relative address counts as another site', () => {
  expect(resolveDocsLink('//docs.acme.test')).toEqual({
    href: '//docs.acme.test',
    external: true,
  })
})
