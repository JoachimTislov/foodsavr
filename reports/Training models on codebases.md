# Don't train yet: measure compiler-checked small models

**You can train a model on a specific codebase, but that does not narrow what it can output in any guaranteed way, and nothing found shows it will write type-correct Dart on its own.** Training shifts probabilities. Guarantees come from a constraint engine at decode time, and no type-level engine for Dart turned up in the research. Fine-tuning a small model is cheap in GPU time (tens of dollars) and has produced real gains on narrow tasks, but results against plain retrieval are mixed, small datasets overfit, and no study shows a repository-tuned small model matching a current frontier model on that repository's work. Owning the hardware to run it costs more per month than a coding subscription at solo volume. The recommended next step is to skip training for now and test a cheap hosted model with code retrieval and a `dart analyze` repair loop on tasks from your own history. Train only if that test shows failures that training can fix.

## Training makes right answers likelier; only constraints forbid wrong ones

Your goal bundles three separate things: a model that knows the codebase (training or retrieval), output that cannot be invalid (constrained decoding), and lower running cost (a smaller model or fewer retries). Each needs its own mechanism.

Constraint engines guarantee that output belongs to a formal language such as a choice list, regex, grammar or JSON schema. This is production-grade in open serving stacks ([vLLM](https://docs.vllm.ai/en/latest/features/structured_outputs/)), and OpenAI accepts custom grammars while warning that grammar-valid output can still be [semantically wrong](https://developers.openai.com/api/docs/guides/function-calling). Syntax is the small problem: only **5 to 9% of non-compiling outputs** in one TypeScript study were syntax errors ([Mündler et al.](https://arxiv.org/pdf/2504.09246)).

Type constraints attack the larger share. The same PLDI 2025 work cut compile errors by **75% and 52%** on two benchmarks, yet raised synthesis pass rates by only 3.5% on average (relative) and added roughly 20 to 60% to median decode time ([paper](https://arxiv.org/pdf/2504.09246)). Its setup was also favourable: because the type engine covers only part of TypeScript, only samples that had already failed to compile were regenerated under constraint. A 2026 study that applied constrainers to everything found that **incomplete constrainers lowered functional correctness**, in the worst case by 97%, by pushing models into unlikely text and timeouts ([Biagiola et al.](https://arxiv.org/abs/2606.21619)). A generation that hits a token or time limit also voids the guarantee.

For Dart you would have to build the engine. The public type-constrained implementation [handles only TypeScript](https://github.com/eth-sri/type-constrained-code-generation) and each language needs its own. A lighter route is to mask identifiers after a `.` using completions, which the [Dart analysis server provides](https://github.com/dart-lang/sdk/blob/main/pkg/analysis_server/tool/lsp_spec/README.md). The method this copies raised a 1.1B model's compile rate from **58.8% to 72.1%** in other languages while slowing decoding 83% in a 6B test, and it guarantees nothing beyond member names ([Monitor-Guided Decoding](https://arxiv.org/html/2306.10763v1)).

Restriction also does not buy compute. Masking leaves the model's forward pass unchanged. Savings come from skipping forced tokens ([LMSYS](https://www.lmsys.org/blog/2024-02-05-compressed-fsm)), shrinking the output layer ([FlashHead](https://arxiv.org/abs/2603.14591)), or retrying less. For app code, the plausible win is templates: your tooling writes the fixed scaffold and the model fills slots, so those tokens are never generated. That is a design inference; no controlled study of it turned up.

Verification does not go away either. Even a perfect type guarantee says nothing about behaviour, so tests and review stay. `dart analyze` followed by a repair attempt gets much of the benefit with no research engineering, although no head-to-head cost comparison with constrained decoding exists.

## Fine-tuning helps small models on narrow tasks, unevenly

The best positive evidence is substantial. On Python assertion completion, adapting a 1.5B model per repository lifted exact match from **46.8% to 64.0%** ([Code2LoRA](https://arxiv.org/html/2606.06492v2)). LoRA is a small add-on set of weights trained on top of a frozen model. The same work shows the risk: per-repository adapters scored below the untouched model on **10.5% of repositories**, which the authors attribute to overfitting small datasets. Their fix, a network trained across many repositories that generates each adapter, is a research system rather than something you run on one app.

Retrieval is the competitor to beat. On Tencent's internal C++, keyword (BM25) retrieval beat fine-tuning, and the two together did best ([Tencent study](https://arxiv.org/html/2505.15179v1)):

| Setup (average of six models, 0.5B to 7B) | Exact match |
|---|---|
| Base model | 24.8% |
| Fine-tuned | 44.2% |
| Keyword retrieval | 53.8% |
| Fine-tuned plus retrieval | 57.4% |

Fine-tuning there also cost about 24% of general coding ability on the HumanEval benchmark. Retrieval had its own price: prompts grew tenfold and throughput fell 78%.

Agentic work, where the model resolves tasks over several steps, has one encouraging result. [SWE-Spot](https://arxiv.org/html/2601.21649) trained a 4B model per repository on 8,000 synthetic trajectories and matched GPT-4.1-mini on its execution average, for about **$2,500 in data generation and $40 in training**. Absolute pass rates stayed low, about 6 to 23% per task, and the targets were mature Python-heavy projects with rich histories.

Specialisation lets a small model replace a large one mainly on closed, automatically checkable tasks such as [API calls](https://arxiv.org/pdf/2402.09615) or a [domain-specific language](https://arxiv.org/pdf/2609.23367), often measured against older frontier models. Counterexamples exist for [harder domain code](https://arxiv.org/pdf/2308.16458). Gains also shrink as base models grow: synthetic-data tuning on a private function library nearly doubled a 3B model's score and added almost nothing at 14B ([study](https://arxiv.org/html/2503.18760v1)).

Dart evidence is thin but not empty. A single-author preprint tuned a 0.5B model on Flutter editing tasks and reached **90% compile/analyze success** when it rewrote whole files, against 50% when it emitted diffs ([Diffs vs Whole Files](https://arxiv.org/pdf/2609.05779)). It shows that output format matters enormously. It does not show functional correctness or any gain over an untuned model.

## A single app supplies too little code and goes stale

For scale, this repository holds about **35,000 lines of non-generated Dart in `lib/` directories and 64,000 including tests and tools** (local count, 2 December 2026), which is roughly half a million tokens at an assumed four bytes per token. Tencent's corpus was [401 million tokens](https://arxiv.org/html/2505.15179v1). No source gives a validated minimum, but training on raw repository text at this size is likely to teach little beyond memorisation. The viable recipe is thousands of task examples, checked by the analyzer and tests, mixed with public Dart and Flutter code, and evaluated on files or commits held out from training.

Weights also age. After code changes, simply putting the diff in the prompt raised a stale model's score on new Flask items from 0.54 to 0.88, incremental fine-tuning reached 0.96 with the right data mix, and a slightly different mix collapsed to 0.29 ([Keeping Code-Aware LLMs Fresh](https://arxiv.org/pdf/2511.14022); small test sets). SWE-Spot saw [no significant decay](https://arxiv.org/html/2601.21649) on mature libraries, which a young app is not. Let weights hold slow-changing knowledge (Dart idioms, project conventions, output format) and let retrieval supply signatures, paths and APIs.

## Hosted models undercut a home GPU at solo volume

GPU time for training is the cheap part. Hosted LoRA training on models under 16B runs about [$0.50 per million training tokens](https://www.spheron.network/blog/fireworks-ai-pricing-2026-inference-api/) (secondary source), so 10 million tokens for three epochs is about $15, and a rented RTX 4090 costs [$0.34 to $0.89 an hour](https://www.runpod.io/pricing). Data generation, evaluation and your time dominate.

Running the model is where the economics turn. The strongest small open model found, [Qwen3.8-27B](https://huggingface.co/Qwen/Qwen3.8-27B) (Apache 2.0, vendor-reported scores), needs about a [24 GB GPU at 4-bit](https://hashnode.com/blog/best-open-weight-llms), a compression that [kept 98.9% of accuracy](https://arxiv.org/html/2411.02355v1) on HumanEval-class tests. An RTX 5090 cost about [$6,500 in late November 2026](https://www.tomshardware.com/pc-components/gpus/lowest-gpu-prices-tracking), or **about $180 a month** written off over three years.

| Option | Price |
|---|---|
| Claude Haiku 5.5, prompts up to 100k ([official](https://platform.claude.com/docs/en/about-claude/pricing)) | $0.10 input, $0.50 output per million tokens |
| Claude Sonnet 5.5 ([official](https://platform.claude.com/docs/en/about-claude/pricing)) | $2 input, $10 output per million tokens |
| Hosted Qwen3.8-27B ([OpenRouter](https://openrouter.ai/qwen/qwen3.8-27b)) | about $0.40 input, $3 output per million tokens |
| Claude Pro or ChatGPT Plus ([secondary](https://www.morphllm.com/comparisons/claude-code-vs-codex)) | $20 a month, usage limits apply |
| Owned RTX 5090 | about $180 a month plus electricity |

An owned card beats hosted Qwen only above roughly **71 million output tokens a month**, about 260 hours of continuous generation. This assumes 75 tokens per second on one stream, 0.7 kW draw, $0.25 per kWh, no resale value and no host PC cost, and it ignores input tokens. Under the same assumptions, electricity alone for single-stream generation exceeds Haiku's output price. Self-hosting makes sense for privacy, offline use or custom weights, not savings. A 12B model with 2.5B active parameters would be lighter but trails badly on agentic benchmarks ([47.0 on SWE-bench Verified](https://huggingface.co/JetBrains/Mellum2.1-12B-A2.5B-Thinking), vendor-reported).

One legal trap matters if you generate training data. Anthropic bars [using outputs as training targets](https://support.claude.com/en/articles/12326764-can-i-use-my-outputs-to-train-an-ai-model) or for open-ended text generators, and [OpenAI](https://cdn.openai.com/osa/openai-services-agreement.pdf) and [Google](https://ai.google.dev/gemini-api/terms-archive/terms_05_20_25) restrict training competing models (the Google text checked is an archived version). SWE-Spot's recipe used a Gemini teacher, so use an openly licensed teacher whose terms you have checked. A repository with much AI-written code raises an open question about whether fine-tuning on it counts; no source addresses it, and this is not legal advice.

## Climb the ladder only as far as failures require

| Option | What it gives | Effort and cost | Verdict |
|---|---|---|---|
| Retrieval plus analyzer and test loop | Current project facts; errors caught after generation | Low; per-token API cost | Start here |
| Templates or a small DSL with a grammar | Guaranteed shape, fewer generated tokens | Low to medium | Use for repetitive code |
| LoRA on a small open model | Conventions and format; possible accuracy gain | Compute tens of dollars; data and evaluation work high | Only after a measured gap |
| Per-repository synthetic-data expert | Best agentic evidence | About $2,500 data in the published recipe | Not justified yet |
| Dart identifier masking or type constraints | Fewer, or within a subset no, type errors | Engineering or research project | Skip |
| Training from scratch | Full control | Not costed; a different scale | Skip |

The next step is a bounded experiment. Take 30 to 50 completed changes from your git history, each with tests that distinguish success from failure. Run a cheap model three ways (alone, with keyword or symbol retrieval, and with retrieval plus up to a few analyzer repair rounds) and run your current model as the ceiling. Record analyzer-clean rate, test pass rate, retries and cost per solved task. API charges should be modest: 50 runs of 100,000 input and 10,000 output tokens cost under $1 at Haiku's lower tier, though longer prompts and repeated calls raise that several times over.

Then read the failures. If they are mostly type errors and unknown symbols that the repair loop fixes, stop; you have the result you wanted without training. If a repetitive task class dominates your volume, template it. If convention or format errors persist, fine-tune one small open model on that task class, with retrieval kept as the same-model baseline and a general coding check for forgetting. These gates are a proposal, not a published protocol.

Key uncertainties remain. No study found covers repository adaptation of a real Dart or Flutter app, compares fine-tuning with agentic code search on a small private codebase, or tracks adapter decay over months on an active app. Most 2025 and 2026 sources cited are preprints, benchmark numbers are not comparable across papers, and several figures were extracted by automated page summaries, so check any number against its source before spending money on it.

## Conclusion

The useful reframing is to treat "type-correct" as a property of the system rather than of the model. A compiler you already own enforces it more reliably than weights can, and for Dart it is the only enforcement available off the shelf. That changes what a custom model is for: lowering the number of attempts needed to pass the compiler and tests, which is worth money only if the attempts it saves cost more than building, evaluating and refreshing it.

For a solo developer, the asset worth building first is the evaluation set. It tells you whether a cheaper model is already good enough today, whether a newly released one is next quarter, and whether fine-tuning ever earns its place.
