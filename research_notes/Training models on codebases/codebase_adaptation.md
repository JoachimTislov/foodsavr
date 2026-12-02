# Training and adapting LLMs on specific codebases (research notes, compiled 2026-12-02)

Reading notes: most 2025-2026 sources are arXiv preprints, not peer reviewed unless a venue is named. Numbers come from fetched pages summarised by a fetch tool or extracted PDF text; verify any headline number against the original before quoting. Numbers are not comparable across papers (different tasks and metrics). "EM" = exact match; "pp" = percentage points.

## Q1. Measured gains and failures of project-specific fine-tuning versus retrieval or prompting

### Takeaway
No method wins consistently: weight adaptation beats retrieval clearly in some setups (Code2LoRA, low-resource APIs, SWE-Spot), BM25 retrieval beats fine-tuning in others (Tencent C++), and the combination was best where tested. Small models gain from adaptation, but small per-repo datasets overfit, fine-tuning can damage general ability, and similarity-metric gains do not guarantee working code.

### Cited Findings

**Tencent industrial study, internal C++ (2025)**
- Setup: DeepSeek-Coder 1.3B/6.7B and Qwen2.5-Coder 0.5B-7B; training/retrieval corpus 120,000 files, 25.5M LOC, 401M tokens; 50,000 test instances. Fine-tuning is plain next-token training (no PEFT variant named). — [RAG or Fine-tuning?](https://arxiv.org/html/2505.15179v1)
- Average over six models (EM / EditSim / BLEU): base 24.79/60.54/41.24; fine-tuned 44.20/73.45/59.62; BM25 RAG 53.76/74.42/65.57; fine-tune + BM25 RAG 57.43/76.90/69.78. — [same](https://arxiv.org/html/2505.15179v1)
- Embedding-based retrieval with CodeBERT performed about like random retrieval. — [same](https://arxiv.org/html/2505.15179v1)
- Catastrophic forgetting: average HumanEval Pass@1 fell from 44.72 to 33.95 (about 24%) after fine-tuning; Qwen2.5-Coder-7B fell 62.20 to 45.73; MBPP fell about 11.7%. — [same](https://arxiv.org/html/2505.15179v1)
- Cost: fine-tuning 3.5-23.2 h (Qwen 0.5B-7B), 18-75 GB GPU memory; BM25 index about 2 min, 10.8 ms per query; but top-5 retrieval raised input from about 246 to about 2,500 tokens and cut throughput 4,031 to 874 tokens/s (about 78%). — [same](https://arxiv.org/html/2505.15179v1)

**Code2LoRA (arXiv 2606.06492, June 2026; Python, assertion completion, Qwen2.5-Coder-1.5B frozen)**
- Static track EM, cross-repo / in-repo: pretrained 45.7/46.8; RAG k=3 39.7/42.1; dependency-resolved context 48.2/49.5; full fine-tune (shared) 51.4/55.9; full FT + RAG 53.9/56.8; single shared LoRA 47.4/50.4; per-repo LoRA n/a / 64.0; Code2LoRA-Static (hypernetwork generates the repo adapter) 63.8/66.2. — [Code2LoRA v1](https://arxiv.org/html/2606.06492v1)
- Version discrepancy: v2 reports that with a calibrated native repo-completion prompt layout RAG scores 47.6/48.0 (versus 44.6/46.1 plain prepending), and all context-injection baselines gain only 1.2-3.4 pp over pretrained. So the v1 "RAG below pretrained" row reflects prompt-format sensitivity; do not quote it alone. — [Code2LoRA v2](https://arxiv.org/html/2606.06492v2)
- On instances that require repository knowledge, RAG (k=3) solves about 10% and Code2LoRA-Static about 38-42%. Failure modes: retrieval misses the key signature; prepended context breaks fill-in-the-middle decoding. — [v2](https://arxiv.org/html/2606.06492v2)
- Per-repo LoRA falls below the pretrained baseline on 41 of 389 repos (10.5%; median 30.7% on those), attributed to overfitting small in-repo datasets; Code2LoRA-Static does so on 1.3%. — [v2](https://arxiv.org/html/2606.06492v2)
- Costs: per-repo LoRA about 5 min training and about 37 MB per repo; Code2LoRA about 8 KB per repo, shared hypernetwork about 679 MB; RAG/dependency context cost about 1.7-2.3x the per-query compute. — [v2](https://arxiv.org/html/2606.06492v2)

**SWE-Spot (arXiv 2601.21649, 2026; one expert per repo, agentic tasks, Qwen3-4B)**
- "Repository-centric" data (teacher-synthesised design analysis, fill-in-the-middle, replayed PR bugs, reproduction tests) vs task-centric data at equal budget: Django issue resolution 20.62 vs 16.95; Django test generation 11.01 vs 4.09; Django QA 75.79 vs 71.59. — [SWE-Spot](https://arxiv.org/html/2601.21649)
- 4B expert execution average 17.12 vs Qwen3-Coder-30B 11.56, CWM-32B 15.88, GPT-4.1-mini 17.85 (statistically matches the last two). Absolute pass rates remain low (about 6-23% per task). — [same](https://arxiv.org/html/2601.21649)
- Oracle file/function hints raised the base 4B only 3.95 to 5.37 and a task-centric model 17.51 to 19.21, while the repo-centric model without hints scored 24.29 (this 24.29 differs from the 20.62 in Table 1; settings apparently differ). — [same](https://arxiv.org/html/2601.21649)
- LoRA rank 128 scored 17.23 vs 24.29 for full fine-tuning (18.36 with oracle hints). — [same](https://arxiv.org/html/2601.21649)

**Industry and organisation-level fine-tuning**
- Meta CodeCompose (InCoder-1.3B fine-tuned on internal code), offline EM public to fine-tuned: Python 23.1 to 48.8%, Hack 14.2 to 57.7%, Flow 18.6 to 52.2%, C++ 23.4 to 40.0%. Data: tens of millions of files, a few billion LOC; 4 days on 128 A100s. This is far beyond small-project scale. — [Meta, ICSE-SEIP 2024](https://arxiv.org/html/2305.12050)
- Same system: 22% acceptance rate over 4.5M single-line suggestions; 8% of changed code authored via the tool. — [Meta](https://arxiv.org/pdf/2305.12050)
- Organisation-specific models (Apache 1,161 Java repos, Spring 68): org-specific T5-small raised EM for 93% of Apache developers (mean +7.84%, median +4.00%) and matched a generic T5-large about 10x its size. Training sets 17.6k-908k instances. No RAG comparison. — [Why Personalizing... Matters, ACM TOSEM](https://arxiv.org/html/2503.14201)
- Two enterprise repos (C/C++ about 13M lines; Java about 1.3M lines): supervised fine-tuning of 8B models on "semantic scope" samples (200k-317k training samples) beat base and RAG on Levenshtein distance; no EM or cost reported, small test sets (156-173), some table garbling. — [Semantic Scopes, 2026](https://arxiv.org/html/2602.05780)

**Private / low-resource APIs (closest analogue to "teach a small model project APIs")**
- Excel-formula functions; 6,440 validated synthetic samples from GPT-4o (about 50% of generations passed validation), LoRA r=64. Execution match base / oracle RAG / FT on raw docs / FT on synthetic QA: Qwen2.5-Coder-3B 15.34/18.94/13.62/28.64; Coder-14B 46.95/53.52/40.22/54.93; Qwen2.5-14B 50.70/49.45/46.64/51.02. Non-oracle RAG often lowered accuracy; fine-tuning on raw documentation often hurt; the synthetic advantage nearly vanishes at 14B. — [Synthetic Function Demonstrations, 2025](https://arxiv.org/html/2503.18760v1)
- HarmonyOS API study: plain-text RAG 9.26% Pass@1 vs 8.33% direct; authors conclude RAG cannot replace synthetic-data fine-tuning in data-scarce settings (seen via search summary only). — [HarmonyOS KG synthesis](https://arxiv.org/pdf/2512.00380)
- Opposite direction for unfamiliar Python-library APIs: documentation retrieval raised pass rate of four LLMs from 0.2144 to 0.4273 (top-5); noisy API names in docs reduce it (search summary only). — [When LLMs Meet API Documentation](https://arxiv.org/pdf/2503.15231)
- DSL generation: optimised RAG matched fine-tuning and handled unseen APIs better; fine-tuned model hallucinated fewer API names (search summary only). — [DSL FT vs RAG](https://arxiv.org/html/2407.02742)

**LoRA specifically**
- For code, LoRA "substantially underperforms full finetuning" in standard low-rank settings but forgets less (Llama-2 7B scale, not project-specific). — [LoRA Learns Less and Forgets Less](https://arxiv.org/abs/2405.09673)

**Long context and retrieval design**
- Long Code Arena completion: BM25 with word-level splitting significantly outperformed dense retrievers and was an order of magnitude faster (search summary only). — [JetBrains Practical Code RAG](https://arxiv.org/pdf/2510.20609)
- For project-level completion, adapting a model to a longer context window mattered more than the composition of training sequences or context composers (search summary only). — [On Pretraining for Project-Level Code Completion](https://arxiv.org/pdf/2510.13697)

**Dart / Flutter**
- Single independent author, Sept 2026: Qwen2.5-Coder-0.5B fine-tuned on 4.7M tokens (about 13.1k examples) of Flutter/Dart editing tasks reached 90.0% "dart_pass" (compile/analyze) with whole-file output vs 50.1% with iterative diffs; a 100M model pretrained from scratch (about 1.95B tokens, 70% Dart) reached 80.2% vs 34.7%. No un-fine-tuned baseline in the table read; dart_pass is not functional correctness; learning-rate bug disclosed in one arm; diff arms got far more tokens. — [Diffs vs Whole Files](https://arxiv.org/pdf/2609.05779)
- Dart AOT decompilation (July 2026): none of six fine-tuned variants gave a statistically significant pass@k gain; CodeBLEU and compile@k could rise while pass@k fell (search summary only; decompilation, not codebase adaptation). — [arXiv 2607.06125](https://arxiv.org/abs/2607.06125)
- Fine-tuning small models (about 3-4B) on a Turkish Flutter Q&A set reported large gains (2025, search summary only, low weight). — [DergiPark](https://dergipark.org.tr/en/download/article-file/4972081)

### Inferences
- For a narrow, cheap model, the sensible order is: BM25/symbol retrieval baseline, then fine-tuning on synthetic task-shaped data, then both. Every fine-tuning claim needs a same-model retrieval baseline with a correctly formatted prompt.
- Retrieval wins grow with corpus size and exploitable duplication (Tencent); weight adaptation wins when the needed knowledge is not lexically retrievable or the model is too small to use context well.
- Gains shrink as the base model gets larger (Excel results; semantic-scopes and org-specific studies point the same way).
- Evaluate with build/analyze/test pass rates on held-out project tasks, plus a general-ability check for forgetting.

### Gaps
- No study found comparing fine-tuning with agentic search or full-repository long context on a small private codebase with a 1-8B model.
- No measured Tabnine, JetBrains (Mellum project-level) or Google results on per-codebase fine-tuning surfaced in searches; Google's published completion figures found were not fine-tuning lifts.
- No repository-adaptation study on a real Dart/Flutter application codebase found.
- No QLoRA-specific per-repository results found.

## Q2. How much code is needed, and what does a small codebase support?

### Takeaway
No source gives a validated minimum. Evidence indicates raw code from a tens-to-low-hundreds-of-KLOC repo is too little for continued pretraining or reliable naive per-repo LoRA; what works at that scale is teacher-generated task data (thousands of samples), a shared or hypernetwork adapter trained across many repos, or retrieval.

### Cited Findings
- Code2LoRA repos: median about 165K tokens (mean about 285K), average about 97 static training tasks per repo. — [Code2LoRA v1](https://arxiv.org/html/2606.06492v1)
- Repos with fewer than 50 training pairs often score below the pretrained baseline (46.8%) with per-repo LoRA; the hypernetwork method stays stable regardless of per-repo data. — [Code2LoRA v2](https://arxiv.org/html/2606.06492v2)
- Still, the average per-repo LoRA (rank 16) reached 64.0% in-repo EM vs 46.8% pretrained on this narrow assertion-completion task; median across repos 62.5%, standard deviation 20.9. — [v2](https://arxiv.org/html/2606.06492v2)
- SWE-Spot used 8k synthetic trajectories per repo (2k-10k in controlled runs) from a Gemini-2.5-Pro teacher: about $2,500 synthesis, about $40 (10 H200 GPU-hours) training; estimated per-task cost $0.1 vs $1 for a 32B generalist, break-even about 3,000 tasks. Target repos were mature projects (Django, SymPy, xarray, pylint etc.) with rich PR history; sizes not reported in the text read. — [SWE-Spot](https://arxiv.org/html/2601.21649)
- Purely synthetic data scored 20.3 vs 18.3 for realistic PR data (Django issues, 2k samples). — [SWE-Spot](https://arxiv.org/html/2601.21649)
- Tencent's smallest tested scale was 30K files: relative EM gain 64.6% (fine-tuning) vs 78.3% (BM25 RAG), 0.5B-3B models; fine-tuning gains flattened from 90K to 120K files while RAG still gained. — [RAG or Fine-tuning?](https://arxiv.org/html/2505.15179v1)
- Meta autocompletion transfer learning: starting from a code-pretrained model greatly reduces the examples needed; small fine-tuning sets overfit and needed lower learning rates (search summary only, 2021). — [Zhou et al.](https://arxiv.org/pdf/2105.05991)
- Vendor practitioner advice (not a study): for small codebases use small LoRA adapters, scale adapter size and steps with codebase size. — [Refact write-up](https://dev.to/refact/open-source-fine-tuning-on-codebase-with-refact-3po1)
- LoRA recipe used in the synthetic Excel study: r=64, lr 5e-5, early stopping, training typically peaking at 1-3 epochs. — [Synthetic Function Demonstrations](https://arxiv.org/html/2503.18760v1)

### Inferences
- Rough arithmetic (assumption of about 10 tokens per line): 20K-200K LOC is about 0.2M-2M tokens. That is hundreds of times below Tencent's 401M-token corpus and about three orders of magnitude below the 1.95B tokens used to pretrain the 100M Dart model. Continued pretraining on the repo alone is therefore unlikely to teach much beyond memorisation.
- A small repo supports: LoRA with early stopping on a few thousand deduplicated, validated task examples (completion/FIM from the repo plus synthetic instructions checked by analyzer and tests), ideally mixed with general or same-framework (public Dart/Flutter) data against overfitting and forgetting.
- A split by time or by file (not random snippets) is needed to detect memorisation.
- A language/framework-level adapter (public Dart/Flutter) plus retrieval for project specifics is the lower-risk design; this is a design inference, not directly tested in any source.

### Gaps
- No learning curve of gain versus repository LOC below 30K files.
- No overfitting measurements (train/held-out gap) for QLoRA on a single small app.
- SWE-Spot results may not transfer to young, small, fast-changing repos or to Dart (tested Python and one JavaScript repo).

## Q3. Staleness, retraining burden and overfitting

### Takeaway
Weight knowledge decays as code changes, though how fast depends on the task and the project's maturity; incremental fine-tuning works only with careful old/new data mixing, and injecting recent diffs or retrieval is often as good or better on new code with no training.

### Cited Findings
- Code2LoRA evolution (commit-derived) track: pretrained cross-repo EM 31.5 vs 45.7 static (the tasks themselves are harder, so not all is staleness); static-snapshot adapter 55.7; commit-updated adapter (Evo) 60.3; shared LoRA 55.1; RAG 23.6 (v1 prompt format). — [Code2LoRA v1](https://arxiv.org/html/2606.06492v1)
- Evo adapter cold build 34-257 s on an H100; per-repo LoRA about 5 min per repo. — [v2](https://arxiv.org/html/2606.06492v2)
- "Keeping Code-Aware LLMs Fresh" (Nov 2025; question-to-file-path task, Flask/SQLAlchemy/Pandas/Poetry, small test sets of 24-48 on Flask): Flask new-only EM: stale base 0.54, diff-in-prompt 0.88, incremental FT with 96 new/192 old 0.96. The 96 new/96 old mix collapsed to 0.29 on new (and 0.13 on old with 96 old/96 new). — [arXiv 2511.14022](https://arxiv.org/pdf/2511.14022)
- Same paper, Pandas: in-context English change summaries reached about 0.80-0.86 on new items while the best incremental fine-tune reached about 0.29-0.35, with old-item accuracy for in-context about 0.21-0.31 vs about 0.35-0.40 for fine-tuning (metric labels in the extracted tables are partly ambiguous). Results were highly sensitive to learning rate, epochs and mix. — [same](https://arxiv.org/pdf/2511.14022)
- Temporal Adaptive Fine-Tuning (Oct 2026): preference optimisation against obsolete knowledge plus replay gave about 18% relative improvement on updated knowledge and roughly doubled retention versus retraining baselines (relative figures only, QA task). — [TAFT](https://arxiv.org/abs/2610.19970)
- SWE-Spot counter-evidence: experts frozen at a 2020 cutoff showed no significant correlation between issue date and resolution rate over about three years (p=0.498), on mature repos. — [SWE-Spot](https://arxiv.org/html/2601.21649)
- Overfitting/forgetting: see Q1 (Tencent HumanEval -24%; per-repo LoRA below baseline on 10.5% of repos). LoRA forgets less than full fine-tuning but learns less. — [Tencent](https://arxiv.org/html/2505.15179v1), [Code2LoRA v2](https://arxiv.org/html/2606.06492v2), [LoRA Learns Less](https://arxiv.org/abs/2405.09673)
- Outdated/deprecated API suggestion is a documented failure of code LLMs under library evolution (search summary only). — [Deprecated APIs study](https://arxiv.org/html/2406.09834v1)

### Inferences
- Plan for fine-tuning to capture slow-changing things (language, framework idioms, project conventions, task format) and leave fast-changing facts (APIs, paths, signatures) to retrieval or current context.
- If retraining: retrain a small adapter from the same clean base on a regenerated dataset, rather than chaining updates; for a model of a few billion parameters or less this is cheap, and data regeneration and evaluation are likely the real cost.
- A small, young, fast-changing app is likely to go stale faster than SWE-Spot's mature libraries.

### Gaps
- No longitudinal measurement of adapter decay over months on a small active application codebase.
- No comparison of retraining cadence versus cost for per-repo QLoRA.
- No staleness data for Dart/Flutter (e.g. across SDK or package major versions).
