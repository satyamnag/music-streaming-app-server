// Entry script: install the Supabase + Clerk stub loaders, then run one test.
// Usage: node test/user-logins-test-register.mjs test/admin-users-logins-api.test.mjs
import { register } from 'node:module'
import { pathToFileURL } from 'node:url'
import path from 'node:path'

register(pathToFileURL(path.join(import.meta.dirname, 'user-logins-test-hooks.mjs')).href)

const target = process.argv[2] || path.join(import.meta.dirname, 'admin-users-logins-api.test.mjs')
await import(pathToFileURL(path.resolve(target)).href)
