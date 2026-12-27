/* Added by Speechfield, see Vendor/transcribe-block-tokens.patch. */
#pragma once
#include <stdbool.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
/* Pieces of text the Cohere Transcribe 2.0 decoder may not pick, in ascending order. n = 0 lifts the block.
 * A run ends early when the best allowed piece trails the blocked one by more than `gap` (logits). */
void speechfield_block_tokens(const int32_t * ids, int n, float gap);
/* Whether the last run ended for that reason. */
bool speechfield_block_hit(void);
#ifdef __cplusplus
}
#endif
