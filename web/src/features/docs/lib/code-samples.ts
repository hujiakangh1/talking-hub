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
export type CodeSample = {
  label: string
  language: string
  code: string
}

const PROMPT = 'Hello!'

export function buildOpenAISamples(baseUrl: string): CodeSample[] {
  return [
    {
      label: 'cURL',
      language: 'bash',
      code: `curl ${baseUrl}/chat/completions \\
  -H "Authorization: Bearer YOUR_API_KEY" \\
  -H "Content-Type: application/json" \\
  -d '{
    "model": "your-model",
    "messages": [{"role": "user", "content": "${PROMPT}"}]
  }'`,
    },
    {
      label: 'Python',
      language: 'python',
      code: `from openai import OpenAI

client = OpenAI(
    base_url="${baseUrl}",
    api_key="YOUR_API_KEY",
)

completion = client.chat.completions.create(
    model="your-model",
    messages=[{"role": "user", "content": "${PROMPT}"}],
)
print(completion.choices[0].message.content)`,
    },
    {
      label: 'JavaScript',
      language: 'javascript',
      code: `import OpenAI from 'openai'

const client = new OpenAI({
  baseURL: '${baseUrl}',
  apiKey: 'YOUR_API_KEY',
})

const completion = await client.chat.completions.create({
  model: 'your-model',
  messages: [{ role: 'user', content: '${PROMPT}' }],
})
console.log(completion.choices[0].message.content)`,
    },
  ]
}

export function buildClaudeSamples(rootUrl: string): CodeSample[] {
  return [
    {
      label: 'cURL',
      language: 'bash',
      code: `curl ${rootUrl}/v1/messages \\
  -H "x-api-key: YOUR_API_KEY" \\
  -H "anthropic-version: 2023-06-01" \\
  -H "Content-Type: application/json" \\
  -d '{
    "model": "your-model",
    "max_tokens": 1024,
    "messages": [{"role": "user", "content": "${PROMPT}"}]
  }'`,
    },
    {
      label: 'Python',
      language: 'python',
      code: `from anthropic import Anthropic

client = Anthropic(
    base_url="${rootUrl}",
    api_key="YOUR_API_KEY",
)

message = client.messages.create(
    model="your-model",
    max_tokens=1024,
    messages=[{"role": "user", "content": "${PROMPT}"}],
)
for block in message.content:
    if block.type == "text":
        print(block.text)`,
    },
    {
      label: 'JavaScript',
      language: 'javascript',
      code: `import Anthropic from '@anthropic-ai/sdk'

const client = new Anthropic({
  baseURL: '${rootUrl}',
  apiKey: 'YOUR_API_KEY',
})

const message = await client.messages.create({
  model: 'your-model',
  max_tokens: 1024,
  messages: [{ role: 'user', content: '${PROMPT}' }],
})
for (const block of message.content) {
  if (block.type === 'text') console.log(block.text)
}`,
    },
  ]
}

export function buildGeminiSamples(rootUrl: string): CodeSample[] {
  return [
    {
      label: 'cURL',
      language: 'bash',
      code: `curl ${rootUrl}/v1beta/models/your-model:generateContent \\
  -H "x-goog-api-key: YOUR_API_KEY" \\
  -H "Content-Type: application/json" \\
  -d '{
    "contents": [{"parts": [{"text": "${PROMPT}"}]}]
  }'`,
    },
    {
      label: 'Python',
      language: 'python',
      code: `from google import genai

client = genai.Client(
    api_key="YOUR_API_KEY",
    http_options={"base_url": "${rootUrl}"},
)

response = client.models.generate_content(
    model="your-model",
    contents="${PROMPT}",
)
print(response.text)`,
    },
    {
      label: 'JavaScript',
      language: 'javascript',
      code: `import { GoogleGenAI } from '@google/genai'

const ai = new GoogleGenAI({
  apiKey: 'YOUR_API_KEY',
  httpOptions: { baseUrl: '${rootUrl}' },
})

const response = await ai.models.generateContent({
  model: 'your-model',
  contents: '${PROMPT}',
})
console.log(response.text)`,
    },
  ]
}

export function buildListModelsSample(baseUrl: string): CodeSample {
  return {
    label: 'cURL',
    language: 'bash',
    code: `curl ${baseUrl}/models \\
  -H "Authorization: Bearer YOUR_API_KEY"`,
  }
}

export function buildClaudeCodeSamples(rootUrl: string): CodeSample[] {
  const variables = [
    ['ANTHROPIC_BASE_URL', rootUrl],
    ['ANTHROPIC_AUTH_TOKEN', 'YOUR_API_KEY'],
    ['ANTHROPIC_MODEL', 'your-model'],
    ['ANTHROPIC_DEFAULT_HAIKU_MODEL', 'your-smaller-model'],
  ]
  return [
    {
      label: 'macOS / Linux',
      language: 'bash',
      code: [
        ...variables.map(([name, value]) => `export ${name}="${value}"`),
        'claude',
      ].join('\n'),
    },
    {
      label: 'Windows PowerShell',
      language: 'powershell',
      code: [
        ...variables.map(([name, value]) => `$env:${name}="${value}"`),
        'claude',
      ].join('\n'),
    },
  ]
}
