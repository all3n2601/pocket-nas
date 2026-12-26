#!/usr/bin/env node
// Fails when a route the server registers is missing from API.md.
//
//   node scripts/check-api-docs.mjs
//
// API.md is the contract, so every `.route("/path", get(..).post(..))` in server/src must show
// up there. The check reads the Rust sources (no build, no dependencies) and then looks for each
// path, and each HTTP method on it, in API.md. Path parameters are compared by position, so
// `{id}` in the code matches `:id`, `{id}` or `{shareId}` in the document.
//
// How a method is matched: a line of API.md counts as documenting `METHOD /path` when the method
// (upper case word) comes before the path on that line. Headings such as
// "### `GET /api/v1/shares/:id/files?path=`" are the usual form. A route that uses `any(..)`
// only needs its path to be present.
//
// Add a route here only when it is an internal detail that must stay out of the contract.
// Give a reason for each entry. Entries are "METHOD /path" or just "/path" (all methods).

import { readdirSync, readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const IGNORE = [
  // "/path/with/{params}",  // why it is intentionally undocumented
]

const root = join(dirname(fileURLToPath(import.meta.url)), '..')
const srcDir = join(root, 'server', 'src')
const apiDoc = readFileSync(join(root, 'API.md'), 'utf8')

const METHODS = ['get', 'post', 'put', 'patch', 'delete']

/** `{id}`, `:id` and `{shareId}` all become `{}` so parameter names may differ. */
function normalize(path) {
  return path
    .replace(/\{[^}]*\}/g, '{}')
    .replace(/:[A-Za-z_][A-Za-z0-9_]*/g, '{}')
    .replace(/(.)\/+$/, '$1')
}

/** Text of the balanced `( ... )` group that starts at `open` (index of the `(`). */
function balanced(text, open) {
  let depth = 0
  for (let i = open; i < text.length; i++) {
    const c = text[i]
    if (c === '(') depth++
    else if (c === ')' && --depth === 0) return text.slice(open + 1, i)
  }
  return text.slice(open + 1)
}

/** Every `.route("path", handlers)` outside `#[cfg(test)]` code, as `{ path, methods }`. */
function serverRoutes() {
  const routes = []
  for (const file of readdirSync(srcDir).filter((f) => f.endsWith('.rs'))) {
    let source = readFileSync(join(srcDir, file), 'utf8')
    const testStart = source.indexOf('#[cfg(test)]')
    if (testStart !== -1) source = source.slice(0, testStart)
    for (const match of source.matchAll(/\.route\(\s*"([^"]+)"\s*,/g)) {
      const open = source.indexOf('(', match.index)
      const call = balanced(source, open)
      const handlers = call.slice(call.indexOf(',') + 1)
      const methods = new Set()
      for (const m of handlers.matchAll(/\b(get|post|put|patch|delete|any)\s*\(/g)) {
        methods.add(m[1] === 'any' ? 'any' : m[1].toUpperCase())
      }
      routes.push({ file, path: match[1], methods: [...methods] })
    }
  }
  return routes
}

/** Pairs `METHOD normalizedPath` and bare normalized paths that API.md mentions. */
function documented() {
  const paths = new Set()
  const pairs = new Set()
  const pathRe = /(\/api\/v1\/[A-Za-z0-9_\-/{}:.]*|\/healthz\b|\/mcp\b)/g
  for (const line of apiDoc.split('\n')) {
    for (const m of line.matchAll(pathRe)) {
      const path = normalize(m[1].replace(/[.]+$/, ''))
      paths.add(path)
      const before = line.slice(0, m.index)
      for (const method of before.matchAll(/\b(GET|POST|PUT|PATCH|DELETE)\b/g)) {
        pairs.add(`${method[1]} ${path}`)
      }
    }
  }
  return { paths, pairs }
}

const ignored = new Set(IGNORE.map((entry) => entry.trim()))
const { paths, pairs } = documented()
const problems = []
const seen = new Set()

for (const route of serverRoutes()) {
  const path = normalize(route.path)
  if (ignored.has(route.path) || ignored.has(path)) continue
  if (!paths.has(path)) {
    problems.push(`${route.path} (${route.file}) is not in API.md`)
    continue
  }
  for (const method of route.methods) {
    if (method === 'any') continue
    const key = `${method} ${path}`
    if (seen.has(key) || ignored.has(`${method} ${route.path}`) || ignored.has(key)) continue
    seen.add(key)
    if (!pairs.has(key)) problems.push(`${method} ${route.path} (${route.file}) is not in API.md`)
  }
}

if (problems.length > 0) {
  console.error('API.md is missing routes that the server registers:\n')
  for (const problem of problems) console.error(`  - ${problem}`)
  console.error(
    '\nDocument each one in API.md (path, method, auth, request and response, status codes).',
  )
  process.exit(1)
}

console.log(`API.md covers all ${seen.size} method and path pairs the server registers.`)
