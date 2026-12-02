# Restricting a code model's possible output

## What can be guaranteed by construction versus only made likelier?

### Takeaway
A constraint engine can guarantee membership in the formal language it implements (a choice list, regex, CFG, JSON-schema subset, or a sound type subset), provided generation terminates normally. It does not guarantee that the program does what was asked; unit-test success only becomes likelier, and can get worse when the constrainer does not match the real language.

### Cited Findings
Guaranteed (within the engine's language):
- vLLM offers `choice`, `regex`, `grammar` (context-free EBNF), `json` (schema) and `structural_tag` constraints, with XGrammar or llguidance as backends. — [vLLM docs](https://docs.vllm.ai/en/latest/features/structured_outputs/)
- Anthropic structured outputs constrain responses to a JSON Schema subset. Recursive schemas, `oneOf`, `not`, numeric limits and string-length limits are not supported. The page section on refusals and `max_tokens` exceptions was not read. — [Claude docs](https://platform.claude.com/docs/en/build-with-claude/structured-outputs)
- OpenAI custom tools accept a Lark or regex grammar, enforced with llguidance. Some Lark features (lookarounds, lazy quantifiers, priorities, templates, `%declare`) are unsupported, complex grammars may be rejected, and the constraint is syntactic only: output can be grammar-valid but semantically wrong. — [OpenAI function calling guide](https://developers.openai.com/api/docs/guides/function-calling)
- A developer forum thread is titled "Custom Lark tool outputs are not guaranteed to conform to the CFG?" (only the title and opening were seen; resolution unknown). — [OpenAI community](https://community.openai.com/t/gpt-5-custom-lark-tool-outputs-are-not-guaranteed-to-conform-to-the-cfg/1337673?page=2)
- Type-constrained decoding (Mündler et al., PLDI 2025) uses prefix automata plus a type-inhabitation search. The type search is proven sound but is incomplete by design (pruned to ensure termination), so it can reject well-typed programs. The proofs are on a simply typed core calculus; the TypeScript implementation is an extension tested against the real compiler. — [paper](https://arxiv.org/pdf/2504.09246)
- The same paper: constrained decoding guarantees a valid result upon termination, but "a considerable amount of compilation errors remain" because generation does not terminate within limits (e.g. degenerate method-chaining loops). — [paper](https://arxiv.org/pdf/2504.09246)

Only likelier / can backfire:
- Biagiola et al. (June 2026; 7 models, 2 languages, 2 constrainers, 3 benchmarks): when the constrainer was incomplete, unconstrained decoding beat constrained decoding on functional correctness; incompleteness pushed generation into low-probability regions, causing timeouts and reducing correctness by up to 97%. — [arXiv 2606.21619](https://arxiv.org/abs/2606.21619)
- Format restrictions degraded reasoning performance in "Let Me Speak Freely?" (EMNLP 2024 Industry), with stricter constraints generally worse. — [paper](https://aclanthology.org/2024.emnlp-industry.91)
- CRANE alternates unconstrained reasoning with constrained output and reports up to 10% improvement over baselines on symbolic reasoning benchmarks. — [arXiv 2502.09061](https://arxiv.org/html/2502.09061v4)
- Token boundaries cause traps: a model preferring a merged token the grammar disallows can loop endlessly; naive jump-forward appending can distort next-token probabilities. — [LMSYS blog](https://www.lmsys.org/blog/2024-02-05-compressed-fsm)

### Inferences
- Ladder of guarantees: (1) closed choice / template slots: shape and allowed identifiers fixed; (2) CFG/DSL: parses; (3) sound type constraint: no type errors within the supported subset, if it terminates; (4) tests/behaviour: no guarantee at any level.
- Templates and small DSLs are the easiest route to a strong guarantee, because the DSL can be designed so the grammar is complete (the alignment condition) and invalid operations are inexpressible. I found no controlled study quantifying templates specifically.
- A "stop" caused by a token or time limit voids the guarantee; production use still needs a compiler check.

### Gaps
- No study found measuring code-template / skeleton-filling approaches against free generation.

## Type-constrained and language-server-guided decoding: state and languages (including Dart)

### Takeaway
Full type-constrained decoding is still research code, publicly for a TypeScript subset only; the headline gains were measured under an idealised setup, and a 2026 study found a type constrainer lowering correctness. Nothing was found for Dart.

### Cited Findings
Mündler et al. setup and results ([paper](https://arxiv.org/pdf/2504.09246)):
- Models: Gemma 2 2B/9B/27B, DeepSeek Coder 33B, CodeLlama 34B, Qwen2.5 32B; TypeScript HumanEval (159 tasks, 4 seeds) and MBPP (384 tasks); synthesis, translation, repair.
- IMPORTANT method caveat: because the implementation does not cover all of TypeScript, a sample that compiles unconstrained is kept as is; only failing samples are resampled with the constraint ("emulate" full support). Generation cut off at 300 s.
- Implementation: 11,249 lines of Python. It requires annotations on function parameters/returns, variables to be annotated or initialised, and annotations for the first callback parameter in some built-ins.
- Syntax errors were only 9.0% (HumanEval) and 4.9% (MBPP) of non-compiling synthesis/translation outputs, so syntax-only constraining has little headroom.
- Compile errors in synthesis/translation fell 75.3% (HumanEval) and 52.1% (MBPP). (The Table 2 caption instead gives 74.8% and 56.0% for synthesis.)
- pass@1 rose on average (relative) 3.5% in synthesis, 5.0% in translation, 37.0% in repair; 53.7% more compile errors were repaired.
- Examples (HumanEval synthesis, compile errors vanilla -> types): Gemma 2 2B 103 -> 44; 9B 45 -> 13; 27B 15 -> 2; Qwen2.5 32B 17 -> 2.

Counter-evidence:
- Biagiola et al., TypeScript HumanEval, temperature 0.1, pass rate unconstrained -> type-constrained: Gemma-2 2B 35.7 -> 32.0; 9B 58.4 -> 50.5; 27B 70.4 -> 67.6; Qwen-2.5 32B 82.3 -> 72.3; DeepSeek-Coder 33B 74.8 -> 68.0; CodeLlama 34B 50.3 -> 46.5. Type/syntax-correct share also often fell (e.g. Qwen 32B 98.1% -> 90.9%). Constrained runs hit token/time limits in about 1-4% of cases versus near zero unconstrained. — [arXiv 2606.21619](https://arxiv.org/html/2606.21619) (numbers extracted by an automated page summariser; verify against the table before quoting)
- Same study: fine-tuning Gemma-2 2B on the constrainer narrowed the gap (32.0 constrained vs 32.1 unconstrained after fine-tuning, against 32.8/35.7 reference figures) but did not remove the bias. — [arXiv 2606.21619](https://arxiv.org/html/2606.21619)

Languages and tooling:
- The official repository "currently only handles TypeScript", is a reproduction package (6 commits, ~107 stars, MIT), and its FAQ knew of no implementations for other languages as of June 2025; each language needs a manually built engine. — [GitHub](https://github.com/eth-sri/type-constrained-code-generation)
- ChopChop (POPL 2026) is a programmable semantic-constraining framework whose type-safety application also targets a TypeScript subset. — [arXiv 2509.00360](https://arxiv.org/html/2509.00360v2)
- TreeCoder (PLDI 2026) covers Python, SQL and Rust and treats compilers/language servers (rust-analyzer) and tests as constraints in tree search. — [arXiv 2511.22277](https://arxiv.org/html/2511.22277v2)
- Monitor-Guided Decoding (NeurIPS 2023) uses static analysis (language-server style) to mask identifier tokens at trigger points such as after a dereference; evaluated beyond Java on C# and Rust. — [paper](https://arxiv.org/abs/2306.10763), [Microsoft Research](https://www.microsoft.com/en-us/research/?p=974121)
- STALL+ uses a static analyzer during decoding to boost (not hard-restrict) valid tokens, and compilers/linters to filter candidates afterwards. — [paper](https://mingwei-liu.github.io/assets/pdf/arxiv2024STALL.pdf)
- The Dart analysis server implements LSP completion and completion-item resolve, with an option to suggest symbols from unimported libraries. — [dart-lang/sdk lsp_spec](https://github.com/dart-lang/sdk/blob/main/pkg/analysis_server/tool/lsp_spec/README.md)

### Inferences
- The two TypeScript results are not directly contradictory: ETH only constrains samples that already failed (so correct outputs cannot be lost), while the 2026 study applies an incomplete constrainer to everything. The deployable equivalent of ETH's numbers is "generate freely, type-check, resample constrained on failure".
- For Dart: no ready type constrainer. Practical options are (a) analyzer-in-the-loop (generate, `dart analyze`, repair/resample); (b) MGD-style identifier masking after `.` using analysis-server completions; (c) a custom CFG for a narrow DSL or template. (b) is a limited guarantee (member names only) and an engineering project; completeness of the completion list would matter for the alignment reason above.

### Gaps
- No Dart-specific constrained or type-constrained decoding work found (two searches). Absence in search is not proof of absence.
- No production type-constrained decoder found for Rust, Java or Python; no information on commercial coding assistants using completion-engine masking internally.
- TreeCoder's Rust compile-error numbers were in a part of the page not read.

## Measured effect on compile errors, correctness, latency and cost

### Takeaway
Semantic constraints can cut compile errors by half or more but lift pass rates by only a few percent in synthesis; naive type/static-analysis constraining costs roughly 20-80% extra decode time. Mature grammar engines are far cheaper (tens to hundreds of microseconds per token) but only enforce syntax/shape.

### Cited Findings
- Type-constrained decoding median time per instance rose 19.9-59.5% by model (average 39.1% HumanEval, 52.1% MBPP) in unoptimised Python; 99.4% of tokens were accepted on the first sample-and-check iteration (Gemma 2 2B). Mask-the-whole-vocabulary with the same completion engine timed out (5 min) on every instance. — [paper](https://arxiv.org/pdf/2504.09246)
- Monitor-guided decoding: CodeGen-6B mean decoding time 22.57 s -> 41.34 s (83% slowdown) on 161 instances. — [paper](https://arxiv.org/html/2306.10763v1)
- MGD, SantaCoder 1.1B, 6 generations: compile rate 58.77 -> 72.09; next-identifier match 82.32 -> 88.27; identifier-sequence match 38.09 -> 40.81. — [paper](https://arxiv.org/html/2306.10763v1)
- TreeCoder, CodeLlama-7B MBPP test: baseline 49.6% -> best config 59.2% (that config uses unit tests as a constraint); 13B: 54.1% -> 67.1%. Tree-search overhead without constraints vs Hugging Face: beam ~25% slower, sampling about equal. These runs use multiple samples and tests, not pure single-pass masking. — [arXiv 2511.22277](https://arxiv.org/html/2511.22277v2)
- Syntax-only on TOML with a complete grammar (parse-correct %, unconstrained -> grammar): Gemma-2 2B 58.9 -> 87.2 (exact match 31.3 -> 48.1); Qwen-2.5 32B 89.8 -> 93.4 (40.3 -> 41.3); Qwen3-Coder-Next 80B 91.7 -> 91.9 (62.5 -> 62.5). Removing one optional space from the grammar dropped the 80B model's exact match to 1.9%. — [arXiv 2606.21619](https://arxiv.org/html/2606.21619)

### Inferences
- Gains shrink as models get stronger; the stronger the model, the rarer the intervention.
- Compare against the cheap alternative of compile-and-retry: constraint overhead is paid on every constrained sample, retries only on failures. I found no head-to-head cost measurement of constrained decoding versus compiler-feedback retries.

### Gaps
- No dollar-cost or end-to-end cost-per-solved-task study found.
- No measurements on large 2026 frontier coding models with type constraints.

## Does output-space restriction reduce compute per token, or only errors/retries?

### Takeaway
Masking logits does not reduce model compute: the forward pass is the same and the constraint adds CPU work. Savings come only from skipping forced tokens (jump-forward / grammar drafting), from physically shrinking the output head (vocabulary trimming), or from fewer retries.

### Cited Findings
- Vanilla and type-constrained decoding run LLM inference once per selected token; the constraint adds a check loop on top. — [Mündler et al.](https://arxiv.org/pdf/2504.09246)
- SGLang compresses single-transition FSM paths so forced spans are processed in one pass; reported up to 2x lower latency and 2.5x higher throughput on regex/JSON tasks (llama-7B, A10) against then-competitors, so the gain is not all from jump-forward. Retokenising after a jump adds about 4% overhead. — [LMSYS](https://www.lmsys.org/blog/2024-02-05-compressed-fsm)
- Grammar-as-a-Drafter (arXiv, Nov 2026) merges grammar-forced tokens into speculative-decoding drafts on a JSON benchmark: 2.66-2.81x faster at batch 1, 1.14-1.70x at batch 64; output distribution can shift versus standard masking. — [arXiv 2611.28349](https://arxiv.org/abs/2611.28349)
- The classification (LM) head can be up to 60% of parameters and about 50% of inference compute in some small models; a replacement head gives up to 1.75x speedup (Llama-3.2, Gemma-3, Qwen-3). This is head redesign, not grammar masking. — [FlashHead](https://arxiv.org/abs/2603.14591)
- Static vocabulary trimming in small tied-embedding models: about 16% (prefill-heavy) and 24% (decode-heavy) speedup at the aggressive setting in one vendor blog's Qwen3-0.6B tests; much smaller gains elsewhere. — [SqueezeBits](https://blog.squeezebits.com/vocabulary-trimming-methods)
- Trimming only the draft model's head (target verifies full vocabulary): one llama.cpp issue measured just 88.4 -> 89.6 tok/s on code with a public map (93.4 with a private code-heavy map). Small, informal benchmark. — [llama.cpp #25187](https://github.com/ggml-org/llama.cpp/issues/25187)
- VocabTrim (drafter-head pruning) reports latency and memory savings without retraining. — [arXiv 2506.22694](https://arxiv.org/pdf/2506.22694)

### Inferences
- Restricting vocabulary at runtime with a mask saves nothing in the transformer layers. Computing only the allowed rows of the LM head is possible in principle but depends on engine support; its ceiling is the head's share of compute, which is small for large models.
- Jump-forward helps most on boilerplate-heavy formats (JSON keys, fixed templates). Code has fewer long forced spans. Code templates where the harness supplies the fixed text (model generates only slots) remove those output tokens altogether and are probably the largest and most reliable saving. This is reasoning, not a measured result.
- A code-only trimmed vocabulary risks rare identifiers, natural-language strings and non-English text (relevant to localised apps).

### Gaps
- No measurement found of LM-head share for large code models, or of jump-forward speedup on general-purpose code generation.

## Tooling maturity (XGrammar, Outlines, llguidance, hosted APIs)

### Takeaway
Syntax/schema constraining is production-grade (XGrammar and llguidance in vLLM, SGLang and others; hosted APIs). Type-level constraining is not.

### Cited Findings
- llguidance: about 50 µs CPU per token mask (128k tokenizer), negligible startup; under 1% of masks exceed 1 ms, 0.001% exceed 10 ms; JSON Schema subset, regex, Lark-like CFG; v1.0.0 June 2025; integrated in Guidance, llama.cpp, SGLang, vLLM, Chromium, mistral.rs, onnxruntime-genai, and OpenAI. MIT. — [GitHub](https://github.com/guidance-ai/llguidance) (self-reported)
- Original XGrammar reports under 40 µs per token for JSON/CFG and under 200 µs for XML and Python-DSL grammars. — [arXiv 2411.15100](https://arxiv.org/pdf/2411.15100) (self-reported, seen via search summary)
- XGrammar-2 (ACM CAIS '26): over 6x faster tool-calling grammar compilation than prior methods; end-to-end latency within about 6% of unconstrained; about 7x end-to-end speedup over XGrammar on dynamic function calling; reports llguidance at ~250 µs/token (Harmony format) and >1000 µs (Llama tool format). — [arXiv 2601.04426](https://arxiv.org/pdf/2601.04426) (self-reported, competitor comparison)
- CFGzip (2026) reports XGrammar2 struggling with complex CFGs: on a "Bython" task at batch 16, constrained runs timed out after 24 h; its compression cuts unbatched overhead up to 45x there. — [arXiv 2605.29986](https://arxiv.org/html/2605.29986v2) (seen via search summary)
- Current vLLM backends are XGrammar and guidance (llguidance); `lm-format-enforcer` was removed in v0.35.0. — [vLLM docs](https://docs.vllm.ai/en/latest/features/structured_outputs/)
- Anthropic compiles a grammar on first use of a schema (extra latency), cached 24 h; changing the output format invalidates the prompt cache (a cost effect). — [Claude docs](https://platform.claude.com/docs/en/build-with-claude/structured-outputs)

### Inferences
- Hosted frontier APIs expose schema constraints (and, for OpenAI, CFG tools) but no way to plug in a type checker per token; type-constrained decoding needs self-hosted open-weight models.

### Gaps
- Outlines' current (late 2026) maturity and benchmarks were not directly checked; only an old version (v0.2.11) appears as a baseline in XGrammar-2, where it did not support dynamic tool-calling structures in SGLang.
- No neutral head-to-head benchmark of current XGrammar-2 and llguidance found.

## Can restriction let a smaller model replace a larger one?

### Takeaway
On narrow mechanical metrics (parses, compiles, next identifier) sometimes yes; on functional correctness generally no, based on the evidence found. Narrow DSL or structured tasks are the most plausible case but lack direct code evidence.

### Cited Findings
- MGD: SantaCoder 1.1B with monitoring beat text-davinci-003 on compile rate (72.09 vs 61.69) and next-identifier match (88.27 vs 85.84) at 6 generations, but stayed behind on identifier-sequence match (40.81 vs 45.08) and prefix match (31.35 vs 35.90). — [paper](https://arxiv.org/html/2306.10763v1)
- Type constraints, HumanEval synthesis: Gemma 2 9B constrained had 13 compile errors vs 27B unconstrained 15, but pass@1 was 58.3 vs 69.5. 2B constrained pass@1 30.2 vs 9B unconstrained 56.6. — [Mündler et al.](https://arxiv.org/pdf/2504.09246)
- TreeCoder: CodeLlama-7B best config (59.2%) exceeded unconstrained 13B (54.1%) on MBPP test, but constrained 13B reached 67.1%; the configuration relies on unit tests and search (extra compute). — [arXiv 2511.22277](https://arxiv.org/html/2511.22277v2)
- Non-code: Sequential Monte Carlo grammar steering raised a 0.5B model's target-grammar accuracy from 58% to 98% on a language-learning task, beating a model 140x larger. — [arXiv 2610.39800](https://arxiv.org/html/2610.39800v1) (seen via search summary)
- A 2026 DSL-generation study found parameter count not necessarily indicative of better DSL generation (prompting only; no constraint-plus-fine-tune comparison). — [arXiv 2605.15865](https://arxiv.org/html/2605.15865v1) (seen via search summary)

### Inferences
- Constraints fix form errors, not knowledge or reasoning errors; a small model can substitute only where form errors are the dominant failure (extraction, tool calls, small DSLs, template slots).
- Suggested evaluation order for a codebase-specific small model: measure the share of failures that are syntax/type/unknown-symbol errors; try compile-and-repair; then narrow output with templates/DSL/grammar; fine-tune with outputs in the constrained format (the alignment result suggests training and constraint should match); only then consider custom completion-engine masking.

### Gaps
- No study found where a fine-tuned small model plus constraints matches a larger frontier model on real repository-level code tasks.
