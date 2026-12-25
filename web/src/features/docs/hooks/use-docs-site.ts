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
import { useChatPresets } from '@/features/chat/hooks/use-chat-presets'
import { useStatus } from '@/hooks/use-status'
import { useSystemConfig } from '@/hooks/use-system-config'
import { getApiBaseUrl } from '@/lib/api-base-url'
import { parseHeaderNavModulesFromStatus } from '@/lib/nav-modules'

/** What the docs say about this particular site, from its public settings. */
export function useDocsSite() {
  const { systemName } = useSystemConfig()
  const { status } = useStatus()
  const { chatPresets } = useChatPresets()
  const statusData = status as Record<string, unknown> | null
  const baseUrl = getApiBaseUrl(
    statusData?.server_address,
    window.location.origin
  )
  const contactEmail = statusData?.contact_email

  return {
    name: systemName,
    /** For OpenAI-compatible clients, ends with `/v1`. */
    baseUrl,
    /** For clients that add the version to the path themselves. */
    rootUrl: baseUrl.slice(0, -'/v1'.length),
    hasModelSquare: parseHeaderNavModulesFromStatus(statusData).pricing.enabled,
    hasCherryStudioImport: chatPresets.some((preset) =>
      preset.url.startsWith('cherrystudio://')
    ),
    registrationOpen: statusData?.register_enabled !== false,
    contactEmail: typeof contactEmail === 'string' ? contactEmail.trim() : '',
  }
}
