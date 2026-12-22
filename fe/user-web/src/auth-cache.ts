import type { QueryClient } from '@tanstack/react-query'

export function clearPrivateQueries(queries: QueryClient) {
  // Public catalog observers also run while the initial session is being restored.
  // Removing their active queries leaves those pages waiting on a cancelled request.
  queries.removeQueries({ predicate: (query) => query.queryKey[0] !== 'public-catalog' })
}
