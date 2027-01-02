// ESM loader hooks for the admin Signed-up users login API integration test.
// Replaces Supabase with the existing in-memory stub and @clerk/backend with
// the fixture Clerk client in clerk-stub.mjs.
import { pathToFileURL } from 'node:url'
import path from 'node:path'

const SUPABASE_STUB = pathToFileURL(path.join(import.meta.dirname, 'supabase-stub.mjs')).href
const CLERK_STUB = pathToFileURL(path.join(import.meta.dirname, 'clerk-stub.mjs')).href

export async function resolve(specifier, context, nextResolve) {
  if (specifier === '@supabase/supabase-js' || specifier.startsWith('@supabase/supabase-js/')) {
    return { url: SUPABASE_STUB, shortCircuit: true, format: 'module' }
  }
  if (specifier === '@clerk/backend' || specifier.startsWith('@clerk/backend/')) {
    return { url: CLERK_STUB, shortCircuit: true, format: 'module' }
  }
  return nextResolve(specifier, context)
}
