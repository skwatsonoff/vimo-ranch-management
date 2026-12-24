# Working on VIMO (Claude, ChatGPT/Codex and other assistants)

Read [VIMO_MASTER_HANDOFF.md](VIMO_MASTER_HANDOFF.md) first, and
[docs/VIMO_VOICE_HANDOFF.md](docs/VIMO_VOICE_HANDOFF.md) for voice. Answer the
owner in Tamil script.

## Before any fix or upgrade of the voice assistant

The owner asked for this to happen by itself, without sending or checking
anything:

1. Run `tools/voice_review/get.sh <folder outside the repository>` and read the
   `review.md` it prints. It holds the real conversations with VIMO and says
   how to judge them. ([How it works](tools/voice_review/README.md))
2. Decide for each conversation: heard right, understood right, did the right
   thing, answered so that it was heard, fast enough?
3. Fix what was wrong, then what could be better. Add each sentence that went
   wrong to `test/voice_conversation_test.dart`, with invented names.
4. Tell the owner in Tamil what was right, what was wrong and what changed.

This repository is public: never commit a conversation or quote one in an
issue or pull request. If the copy cannot be fetched, say so and go on.
