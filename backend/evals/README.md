# The prompt suite

Real sentences, asked of the real Claude, to see that the Pathfinder understands riders. Run it by
hand after changing the prompt (`SYSTEM` in `app/pathfinder/talk.py`), the model, or how a message
becomes a plan (`app/pathfinder/edits.py`).

**CI never runs it.** It costs money, needs the network, and a model is allowed to read one odd
sentence differently today. A plain `pytest` does not collect it, and it skips itself if CI or a
wider run ever does.

```bash
cd backend
.venv/bin/pytest evals -q --tb=no                    # everything: about 90 seconds and 30 cents
.venv/bin/pytest evals/test_messages.py -q --tb=no   # one part
.venv/bin/pytest evals -q --tb=no -k "pub"           # only what has "pub" in it
.venv/bin/pytest evals -q --tb=no --times 3          # ask three times: is a miss steady, or chance?
.venv/bin/pytest evals -q --tb=no --model claude-sonnet-5-6 --effort medium
```

It needs `ANTHROPIC_API_KEY`, in the environment or in `backend/.env`. The price above is for Haiku 5.5;
Opus costs about forty times that. The end of a run lists every miss, the score by group, and
what it cost.

| Part | Cases | What it asks |
|---|---|---|
| `test_messages.py` | about 410 | One sentence, and the changes it should be read as. In groups: typing in a hurry, other languages, lengths, where a stop goes, roads, changes of mind, wishes nobody can grant, tricks and so on |
| `test_talks.py` | 30 | A conversation of three to seven messages. After each one the whole plan is compared, so what a message did not mention has to be as it was |
| `test_rides.py` | 31 | What is typed, through the whole planner: is the pub after the park, is the length kept, is there a reason when something is missing |

The rides use the test router and a made-up map, so they do not say whether real roads are any
good. `scripts/pathfinder_benchmark.py` does that.

## Reading the score

A model never gets everything. Before the prompt goes live, look for a group that has dropped, and
run a new miss with `--times 3`: one that fails every time is worth a line in the prompt.

## Adding a case

Put the sentence in its group in `messages.py`, `talks.py` or `rides.py`. Write down what the rider
means **before** looking at what the model says. In `messages.py`:

- `c(...)` has to come out. Only the fields you name are compared.
- `may(...)` is as right as leaving it out.
- `either([...], [...])` is for a sentence that can fairly be read in more than one way.

When a rider reports a misread sentence, add it here first and see it fail.
