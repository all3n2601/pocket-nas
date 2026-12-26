import type { SearchResult } from "../../types";

export type Listing = { results: SearchResult[]; hasMore: boolean };

export type Outcome = {
  trashed: number;
  failed: { share_id: number; path: string; error: string }[];
  /** Bytes that left the library, counting files inside trashed folders. */
  freed: number;
};

/** What the confirmation dialog tells the owner is about to happen. */
export type ConfirmInfo = {
  count: number;
  bytes: number;
  names: string[];
  folders: string[];
};
