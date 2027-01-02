// In-memory Clerk Backend API stub for server integration tests.
// Imported by test/user-logins-test-hooks.mjs, which replaces @clerk/backend.
//
// Fixtures:
//   user_1 -> 105 sessions (60 Web, 45 Play) so getSessionList must paginate
//   user_2 -> 0 sessions (must render a truthful 0, not unavailable)
//   user_3 -> getSessionList throws (must render unavailable/null, not 0)
export const state = {
  calls: { usersList: [], sessions: [] },
  users: [
    {
      id: 'user_1', username: null, firstName: 'One', lastName: 'User',
      primaryEmailAddressId: 'email_1',
      emailAddresses: [{ id: 'email_1', emailAddress: 'one@example.com' }],
      createdAt: Date.parse('2026-11-01T10:00:00Z'),
      lastSignInAt: Date.parse('2027-01-02T10:00:00Z'),
    },
    {
      id: 'user_2', username: null, firstName: 'Two', lastName: 'User',
      primaryEmailAddressId: 'email_2',
      emailAddresses: [{ id: 'email_2', emailAddress: 'two@example.com' }],
      createdAt: Date.parse('2026-11-02T10:00:00Z'),
      lastSignInAt: null,
    },
    {
      id: 'user_3', username: null, firstName: 'Three', lastName: 'User',
      primaryEmailAddressId: 'email_3',
      emailAddresses: [{ id: 'email_3', emailAddress: 'three@example.com' }],
      createdAt: Date.parse('2026-11-03T10:00:00Z'),
      lastSignInAt: Date.parse('2027-01-01T10:00:00Z'),
    },
  ],
  sessions: new Map(),
}

const base = Date.parse('2027-01-02T10:00:00Z')
const many = []
for (let i = 0; i < 105; i++) {
  const web = i < 60
  many.push({
    id: 'sess_' + i,
    clientId: 'client',
    userId: 'user_1',
    status: 'active',
    createdAt: base - i * 3600_000,
    lastActiveAt: base - i * 3600_000 + 60_000,
    latestActivity: {
      browserName: web ? (i % 2 === 0 ? 'Chrome' : 'Safari') : 'OkHttp',
      browserVersion: '1',
      deviceType: web ? 'desktop' : 'mobile',
      isMobile: !web,
    },
  })
}
state.sessions.set('user_1', many)
state.sessions.set('user_2', [])

export const createClerkClient = () => ({
  users: {
    async getUserList(params = {}) {
      state.calls.usersList.push({ ...params })
      const all = [...state.users].sort((a, b) => b.createdAt - a.createdAt)
      const offset = Number(params.offset) || 0
      const limit = Number(params.limit) || 10
      return { data: all.slice(offset, offset + limit), totalCount: all.length }
    },
    async getUser(id) {
      return state.users.find((u) => u.id === id) || null
    },
  },
  sessions: {
    async getSessionList(params = {}) {
      state.calls.sessions.push({ ...params })
      const userId = String(params.userId || '')
      if (userId === 'user_3') throw new Error('clerk sessions read failed for user_3')
      const all = state.sessions.get(userId) || []
      const offset = Math.max(Number(params.offset) || 0, 0)
      const limit = Math.max(Number(params.limit) || 10, 1)
      return { data: all.slice(offset, offset + limit), totalCount: all.length }
    },
  },
})

export async function verifyToken() {
  return null
}
