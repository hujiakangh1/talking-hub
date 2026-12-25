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
import { AxiosError, AxiosHeaders } from 'axios'
import i18next from 'i18next'
import { describe, expect, test } from 'vitest'

import { resources } from '@/i18n/config'

import {
  getServerErrorMessage,
  getServerErrorMessageKey,
  translateServerText,
} from './server-error-message'

describe('server error message mapping', () => {
  test('maps the active-session limit to recovery instructions', () => {
    const message = getServerErrorMessageKey({ code: 'AUTH_SESSION_LIMIT' })

    expect(message ?? '').toMatch(/Sign out other sessions/)
    expect(message ?? '').toMatch(/reset your password/)
  })

  test('maps an Axios-shaped issuance limit to rolling-window guidance', () => {
    const message = getServerErrorMessageKey({
      response: { data: { code: 'AUTH_SESSION_ISSUANCE_LIMIT' } },
    })

    expect(message ?? '').toMatch(/rolling window/)
    expect(getServerErrorMessageKey({ code: 'UNKNOWN_CODE' })).toBe(null)
  })

  test('maps stable Telegram bind errors without exposing server text', () => {
    const expected = {
      TELEGRAM_BIND_DISABLED: 'Telegram binding is disabled.',
      TELEGRAM_BIND_INVALID_REQUEST:
        'The Telegram authorization request is invalid or expired.',
      TELEGRAM_BIND_FLOW_INVALID:
        'This Telegram binding request has expired or has already been used.',
      TELEGRAM_BIND_SESSION_INVALID:
        'The login session that started this Telegram binding is no longer valid.',
      TELEGRAM_BIND_ALREADY_BOUND: 'This Telegram account is already bound.',
      TELEGRAM_BIND_USER_DELETED: 'This user account no longer exists.',
      TELEGRAM_BIND_USER_DISABLED: 'This user account is disabled.',
      TELEGRAM_BIND_INTERNAL_ERROR:
        'Telegram binding failed. Please try again.',
    }

    for (const [code, message] of Object.entries(expected)) {
      expect(getServerErrorMessageKey({ code })).toBe(message)
    }

    expect(
      getServerErrorMessageKey({
        response: {
          data: { code: 'TELEGRAM_BIND_INTERNAL_ERROR', message: 'raw detail' },
        },
      })
    ).toBe(expected.TELEGRAM_BIND_INTERNAL_ERROR)
  })

  test('translates message_key with message_params in the active language', async () => {
    i18next.addResourceBundle('zhCN', 'translation', {
      'Quota value exceeds valid range, maximum is {{max}}':
        '额度超出有效范围，最大为 {{max}}',
    })
    await i18next.changeLanguage('zhCN')
    try {
      const data = {
        success: false,
        message: 'Quota value exceeds valid range, maximum is 100',
        message_key: 'Quota value exceeds valid range, maximum is {{max}}',
        message_params: { max: 100 },
      }

      expect(getServerErrorMessage(data)).toBe('额度超出有效范围，最大为 100')
      expect(
        getServerErrorMessage({ isAxiosError: true, response: { data } })
      ).toBe('额度超出有效范围，最大为 100')
    } finally {
      await i18next.changeLanguage('en')
    }
  })

  test('renders an untranslated message_key as English text', () => {
    expect(
      getServerErrorMessage({
        success: false,
        message: 'Channel 7 does not exist',
        message_key: 'Channel {{id}} does not exist',
        message_params: { id: 7 },
      })
    ).toBe('Channel 7 does not exist')
  })

  test('translates a backend source key and leaves upstream text as written', async () => {
    i18next.addResourceBundle('zhCN', 'translation', {
      'Task timed out': '任务超时',
    })
    await i18next.changeLanguage('zhCN')
    try {
      expect(translateServerText(i18next.t, 'Task timed out')).toBe('任务超时')
      const upstream = 'upstream said {{bad}} and $t(Task timed out)'
      expect(translateServerText(i18next.t, upstream)).toBe(upstream)
    } finally {
      await i18next.changeLanguage('en')
    }
  })

  test.each([
    ['en', '45', 'Too many requests. Please try again in 45 seconds.'],
    ['en', '61', 'Too many requests. Please try again in 2 minutes.'],
    ['zhCN', '1200', '请求过于频繁，请20分钟后再试。'],
    ['zhTW', '1200', '請求過於頻繁，請20 分鐘後再試。'],
    ['fr', '1200', 'Trop de requêtes. Veuillez réessayer dans 20 minutes.'],
    ['ru', '1200', 'Слишком много запросов. Повторите попытку через 20 минут.'],
    ['ja', '1200', 'リクエストが多すぎます。20 分後にもう一度お試しください。'],
    ['vi', '1200', 'Quá nhiều yêu cầu. Vui lòng thử lại sau 20 phút nữa.'],
    ['en', undefined, 'Too many requests. Please try again later.'],
    [
      'en',
      'Fri, 25 Dec 2026 00:00:00 GMT',
      'Too many requests. Please try again later.',
    ],
  ])(
    'tells a rate limited %s reader when to try again (Retry-After: %s)',
    async (language, retryAfter, expected) => {
      for (const [code, bundle] of Object.entries(resources)) {
        i18next.addResourceBundle(code, 'translation', bundle.translation)
      }
      await i18next.changeLanguage(language)
      try {
        const error = new AxiosError(
          'Request failed with status code 429',
          'ERR_BAD_REQUEST',
          undefined,
          undefined,
          {
            data: '',
            status: 429,
            statusText: 'Too Many Requests',
            headers: retryAfter ? { 'retry-after': retryAfter } : {},
            config: { headers: new AxiosHeaders() },
          }
        )
        expect(getServerErrorMessage(error)).toBe(expected)
      } finally {
        await i18next.changeLanguage('en')
      }
    }
  )

  test('keeps the reason the server gives with a 429', () => {
    expect(
      getServerErrorMessage({
        isAxiosError: true,
        message: 'Request failed with status code 429',
        response: { status: 429, data: { message: 'Daily limit reached' } },
      })
    ).toBe('Daily limit reached')
  })
})
