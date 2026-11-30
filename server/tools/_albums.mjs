import fs from 'node:fs'
const KEY = process.env.SUPABASE_ANON_KEY
const H = { apikey: KEY, Authorization: `Bearer ${KEY}` }

// 1. what columns exist / is there album metadata?
const one = await (await fetch('https://ngemrcsdfxufxnazeqke.supabase.co/rest/v1/tracks?select=*&limit=1', { headers: H })).json()
console.log('columns on tracks:', Object.keys(one[0]).join(', '))

// 2. look for an album-ish field
const albumKey = Object.keys(one[0]).find((k) => /album|collection|category|series|samhita|volume/i.test(k))
console.log('\nalbum-ish column:', albumKey || '(none)')
if (albumKey) {
  const rows = await (await fetch(`https://ngemrcsdfxufxnazeqke.supabase.co/rest/v1/tracks?select=title,${albumKey}`, { headers: H })).json()
  const groups = {}
  for (const r of rows) (groups[r[albumKey] ?? '(null)'] ||= []).push(r.title)
  for (const [k, v] of Object.entries(groups)) console.log(`\n  [${k}] (${v.length})\n    ${v.join('\n    ')}`)
}
