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
function isLoopback(url: string): boolean {
  if (!URL.canParse(url)) return false
  const { hostname } = new URL(url)
  return (
    hostname === 'localhost' || hostname === '127.0.0.1' || hostname === '[::1]'
  )
}

/**
 * The OpenAI-compatible base URL to show visitors.
 *
 * The backend reports `http://localhost:3000` until an administrator sets the
 * server address. That default is useless to anyone on another machine, so the
 * address the visitor already reached the site at is used instead.
 */
export function getApiBaseUrl(serverAddress: unknown, origin: string): string {
  const configured =
    typeof serverAddress === 'string'
      ? serverAddress.trim().replace(/\/+$/, '')
      : ''
  const usable =
    configured !== '' && (!isLoopback(configured) || isLoopback(origin))
  return `${usable ? configured : origin}/v1`
}
