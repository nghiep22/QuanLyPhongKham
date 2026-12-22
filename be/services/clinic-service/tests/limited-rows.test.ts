import { describe, expect, it } from 'vitest';
import { limitedRows } from '../src/shared/database/limited-rows.js';

describe('limitedRows', () => {
  it.each([[99, 99, false], [100, 100, false], [101, 100, true]])('%i rows give %i items, truncated %s', (count, kept, truncated) => {
    const result = limitedRows(Array.from({ length: count }, (_, index) => index), 100);
    expect(result).toMatchObject({ limit: 100, truncated });
    expect(result.items).toHaveLength(kept);
    expect(result.items[0]).toBe(0);
  });
});
