# Compute and money cost: small specialised code models vs frontier APIs and subscriptions

Researched 2026-12-02. All prices USD. "Secondary" means an aggregator, blog or search summary that was not checked against the primary page. Findings without a "fetched" mark come from search-result summaries; verify before relying on exact numbers.

## Which open small code models (about 0.5B-30B) are current, with licences, scores and hardware needs?

### Takeaway
The strongest current small option found is Qwen3.8-27B (Apache 2.0, about August 2026, fits a 24 GB GPU at 4-bit); Mellum2.1 12B-A2.5B (Apache 2.0) is a current small code-focused MoE. All scores are vendor-reported and use different harnesses.

### Cited Findings
- Qwen3.8-27B (fetched model card): Apache 2.0; citation dated August 2026; SWE-bench Pro 61.7 (Qwen3.6-27B 53.5; card's "Opus 4.6 Max" 53.4); Terminal-Bench 2.1 73.0 (Opus 4.6 Max 78.2); trained with multi-token prediction (MTP). The card gives no hardware requirements. — [Hugging Face](https://huggingface.co/Qwen/Qwen3.8-27B)
- Qwen3.8-27B is an 18 GB download at 4-bit and fits a 24 GB GPU or recent Mac (secondary, fetched). — [Hashnode roundup](https://hashnode.com/blog/best-open-weight-llms)
- Qwen3.6-27B: Apache 2.0, released 22 April 2026, SWE-bench Verified reported as 77.2% (secondary). — [BuildFastWithAI](https://www.buildfastwithai.com/blogs/qwen3-6-27b-review-2026); another summary in the same search reported 68.9% — [Morph](https://www.morphllm.com/qwen-3-6) (which page carried which figure was not confirmed)
- Mellum2.1-12B-A2.5B-Thinking (fetched card): Apache 2.0; 12B total, 2.5B active; SWE-bench Verified 47.0, SWE-bench Pro 28.0, Terminal-Bench 2.1 17.4, LiveCodeBench v6 82.0, HumanEval+ 91.5. Same table: Qwen3.5-9B 50.0 / 38.0 / 21.7 / 75.4 / 89.6; Gemma 4 E4B 23.0 SWE-bench Verified. Improvement over Mellum2 (2.0 SWE-bench Verified) came mainly from reinforcement-learning post-training. GGUF "coming soon". — [Hugging Face](https://huggingface.co/JetBrains/Mellum2.1-12B-A2.5B-Thinking)
- Release date of Mellum2.1 conflicts: reported 8 October 2026 — [MarkTechPost](https://www.marktechpost.com/2026/10/08/jetbrains-releases-mellum2-1-a-12b-moe-open-model-for-coding-agents/); a tracker says 25 November 2026 (possibly the Instruct variant) — [tracker](https://www.nocode.mba/ai-release-tracker/2026/11)
- Qwen3-Coder-30B-A3B-Instruct: Apache 2.0, 30B total / 3.3B active, 262k context. No verified SWE-bench score for the 30B found. — [Raschka gallery](https://sebastianraschka.com/llm-architecture-gallery/models/qwen3-coder-flash-30b-a3b/)
- gpt-oss-20b: Apache 2.0, released August 2025, plus a separate usage policy (secondary). — [codenote](https://codenote.net/en/posts/oss-license-coding-llm-local-guide-2026/)
- Devstral Small reported Apache 2.0; larger Devstral 2 has a revenue-threshold exclusion; Codestral needs a commercial agreement for paid-product use (secondary). — [codenote](https://codenote.net/en/posts/oss-license-coding-llm-local-guide-2026/), [aimadetools](https://www.aimadetools.com/blog/qwen-2-5-coder-vs-codestral/)
- Qwen2.5-Coder (older) comes in 0.5B, 1.5B, 3B, 7B, 14B, 32B; mostly Apache 2.0 but the 3B is reported as non-commercial (secondary). — [vdf.ai](https://vdf.ai/blog/best-local-llm-for-coding/)

### Inferences
- For agentic coding, the 24-32 GB tier (27B dense) is the realistic floor for near-useful quality; a 12B/2.5B-active model is far behind on agentic benchmarks (47 vs 77-class SWE-bench Verified, different harnesses).
- Very small models (0.5B-3B) are mainly candidates for narrow tasks (completion, classification, apply/edit), not agent work.

### Gaps
- No current (late 2026) sub-8B code-specific model with verified benchmarks, licence and VRAM was confirmed.
- gpt-oss-20b and Devstral Small coding scores not found. Search summaries did not attribute each licence claim to a specific page; check model cards.

## Does specialisation allow a smaller model at equal quality?

### Takeaway
Yes for narrow, well-defined tasks with enough verified training data (API calls, DSLs); no solid evidence that fine-tuning makes a small model match frontier models on general agentic coding, and there are counterexamples.

### Cited Findings
- API Pack: fine-tuned CodeLlama-13B reached 49.5% API-call accuracy on unseen-domain ("Level 3") tests vs GPT-4 44.3% and GPT-3.5 39.5% (3-shot retrieved). Old models. — [arXiv 2402.09615](https://arxiv.org/pdf/2402.09615)
- FORM scientific DSL: a fine-tuned 8B model beat a 756B model; authors credit verified task-specific data (non-GPT baseline). — [arXiv 2609.23367](https://arxiv.org/pdf/2609.23367)
- Production NL-to-DSL: fine-tuned small models had comparable quality to a GPT-4 retrieval baseline with lower latency and cost; but fine-tuning on very sparse API-specific data did not improve that subset. — [arXiv 2604.09952](https://arxiv.org/pdf/2604.09952)
- Next-edit prediction: fine-tuned CodeGemma-7B scored 50.95% (LLM-judge), above some closed baselines including GPT-4o; best fine-tune was Qwen2.5-Coder-32B, competitive with top baselines. — [arXiv 2508.10074](https://arxiv.org/html/2508.10074v1)
- Counterexample: fine-tuned StarCoder remained far behind GPT-4 on closed-domain bioinformatics code generation (dataset and base-model size cited). — [arXiv 2308.16458](https://arxiv.org/pdf/2308.16458)
- Prompting vs fine-tuning study on code tasks: results are task-dependent; the best fine-tuned model beat prompted GPT-4 on code generation, but not uniformly across tasks (summary was internally muddled; read the paper). — [arXiv 2310.10508](https://arxiv.org/pdf/2310.10508v1)

### Inferences
- The positive evidence is for closed tasks with automatic verification. Learning a particular private codebase for open-ended agent work is not covered by any of it; retrieval/context is the untested-here alternative.
- Much of the positive evidence compares against 2023-2024 frontier models, so margins against December 2026 models are likely different.

### Gaps
- Found no controlled study showing a model fine-tuned on one repository matching a current frontier model on that repository's tasks.
- Zed Zeta / Cursor-style apply-model engineering figures were not retrieved.

## What do training, fine-tuning and distillation cost?

### Takeaway
LoRA fine-tuning a small model is cheap in compute (single to low tens of dollars for tens of millions of training tokens); data preparation and evaluation, not compute, are likely the main cost.

### Cited Findings
- Fireworks LoRA SFT per 1M training tokens: $0.50 (<16B), $3.00 (16.1-80B), $6.00 (80-300B), $10 (>300B); full-parameter about 2x; tuned models served at base-model price (secondary). — [Spheron](https://www.spheron.network/blog/fireworks-ai-pricing-2026-inference-api/); one tracker lists $16/M for Llama 70B, conflicting — [usagepricing](https://www.usagepricing.com/blueprint/fireworks-ai)
- Together AI: billed on (epochs x training tokens) + (evals x validation tokens); $4 minimum per job; dedicated endpoint hosting billed separately per minute (fetched). — [Together docs](https://docs.together.ai/docs/fine-tuning/pricing)
- Together LoRA for models up to 16B reportedly from $0.48/M tokens (secondary; another guide says $0.34). — [CloudZero](https://www.cloudzero.com/together-ai-pricing/)
- OpenAI is winding down self-serve fine-tuning: closed to new users; eligible existing users can create jobs until 15 December 2026 or January 2027 (sources conflict). — [OpenAI docs](https://developers.openai.com/api/docs/guides/supervised-fine-tuning), [developersdigest](https://www.developersdigest.tech/models/fine-tuning/openai)
- Unsloth stated minimum VRAM, QLoRA / LoRA: 7B 5 / 19 GB; 14B 8.5 / 33 GB; 27B 22 / 64 GB (absolute minimums). — [Unsloth requirements](https://unsloth.ai/docs/get-started/fine-tuning-for-beginners/unsloth-requirements.md)
- Third-party estimates are higher: about 14 GB for 14B and 28 GB for 32B QLoRA. — [Spheron](https://www.spheron.network/blog/gpu-vram-requirements-fine-tune-llm-2026/)
- RunPod on-demand $/h, Secure / Community (fetched): RTX 3090 0.50/0.22; 4090 0.89/0.34; 5090 1.39/0.69; L40S 1.09/0.79; A100 PCIe 2.09/1.19; H100 PCIe 2.89/1.99; H100 SXM 4.39/2.69. Serverless: 3090 0.75; 4090 1.34; 5090 1.89; A100 2.99; H100 5.89. — [RunPod pricing](https://www.runpod.io/pricing)
- Distillation research on code: smaller frozen models producing "rejected" samples used less compute and trained stronger students (7B-72B). No dollar figure retrieved. — [arXiv 2609.38987](https://arxiv.org/pdf/2609.38987)

### Inferences (arithmetic from the rates above; token and hour volumes are assumptions)
- 10M-token dataset x 3 epochs = 30M training tokens: about $15 at $0.50/M (<16B); about $90 at $3/M (16-80B, e.g. a 27B).
- 10 GPU-hours of self-run LoRA on a rented 4090: $3.40 (community) to $8.90 (secure); on H100 PCIe $20-29. Training time itself was not sourced.
- 20 experimental runs multiply these by 20: roughly $70-1,800 across the above options.
- Distillation data generation of 10M output tokens at Claude Opus 5.5 batch output price ($10/M) would be about $100 plus input, but provider terms restrict this use (see last section); an open Apache/MIT teacher avoids that.
- Training a code model from scratch is a different scale from the above and is not a realistic solo route; no figure was researched.

### Gaps
- No reliable 14B/27B fine-tune wall-clock times (the only timing found, 34 s for an 8B on a 4090, is evidently a toy run).
- No end-to-end dollar cost for a code-specific distillation run.
- Together and Fireworks rate tables not verified on the primary pricing pages.

## What do inference hardware and the efficiency techniques (quantization, pruning, speculative decoding) give?

### Takeaway
4-bit weight quantization costs little accuracy on HumanEval, MTP/speculative decoding gives roughly 1.2x to several-fold speedups depending on setup, and pruning evidence for code is weak. GPU prices have risen sharply in 2026.

### Cited Findings
- RTX 5090 lowest US street price about $6,500-6,600 in late November 2026 vs $1,999 MSRP. — [Tom's Hardware tracker](https://www.tomshardware.com/pc-components/gpus/lowest-gpu-prices-tracking), [Shane the Gamer](https://www.shanethegamer.com/research/gpu-price/)
- Used RTX 3090 estimates conflict widely: $699-999 (September 2026) up to $1,500-1,725 (October 2026). — [insiderllm](https://insiderllm.com/guides/rtx-5090-local-ai-benchmarks/), [compute-market](https://www.compute-market.com/blog/gpu-market-trends-pricing-2026)
- Qwen3.8-27B on one RTX 5090, llama.cpp, single stream: 71 tok/s — [llm-speed](https://llm-speed.com/m/qwen3-8-27b); median 84 tok/s at 4-bit — [llamaperf](https://llamaperf.com/engine/llama-cpp/rtx-5090)
- Tom's Hardware found only about 20 tok/s without MTP in a vLLM setup and blamed software; also reports 70-80 tok/s, 100-110 with MTP (configurations unclear from the summary). — [Tom's Hardware](https://www.tomshardware.com/tech-industry/artificial-intelligence/benchmarking-qwen-3-8-27b-on-rtx-5090-and-beyond-vram-capacity-alone-cant-overcome-severe-software-and-inference-engine-bottlenecks)
- One 5090 with MTP, 4 concurrent requests of 2,048 tokens: 425 tok/s aggregate (video transcript). — [wiselychen](https://en.wiselychen.com/en/youtube-qwen38-27b-rtx5090-sglang-vllm-mtp-transcript/)
- Two 5090s, vLLM, W4A16: 149-156 tok/s at 1 request, 778 at 8, 1,318 at 32 (vendor test). — [Paraloncloud](https://paraloncloud.com/resources/two-rtx-5090-qwen3-8-27b-vllm-benchmark)
- Quantization, 500k+ evaluations: on HumanEval/HumanEval+, 8-bit recovered 99.9% and 4-bit 98.9% of accuracy. — [arXiv 2411.02355](https://arxiv.org/html/2411.02355v1)
- Another study: accuracy near baseline at 8 and 4 bit but effects depend on model and task; 4-bit had the most code-quality issues. — [arXiv 2411.10656](https://arxiv.org/pdf/2411.10656)
- Activation quantization is much more damaging than weight-only quantization (CodeGen-2B, 4-bit activations collapsed output). — [arXiv 2303.05378](https://arxiv.org/pdf/2303.05378)
- Pruning: Flab-Pruner removed about 22% of parameters while keeping about 97% of original performance on code tasks. — [arXiv 2412.15921](https://arxiv.org/html/2412.15921)
- Counter-evidence: a student project saw about 50% coding performance drop after removing 10% of layers in Llama (not peer-reviewed). — [Stanford CS224N report](https://web.stanford.edu/class/cs224n/final-reports/256911740.pdf)
- Speculative decoding: DFlash authors claim over 6x lossless acceleration and up to 2.5x the speedup of EAGLE-3 (greedy average 4.9x). — [arXiv 2602.06036](https://arxiv.org/html/2602.06036v2)
- Smaller gains elsewhere: Llama-3.1-8B coding on a 4090, DFlash 3.32x vs EAGLE-3 2.88x (order as reported in a muddled summary; verify). — [arXiv 2606.07710](https://arxiv.org/pdf/2606.07710)

### Inferences
- Quantization is the main practical lever (fits a 27B in 24 GB); pruning is not worth a solo developer's effort on current evidence; speculative decoding/MTP is a free-ish speed gain where the engine supports it, but do not budget on the headline multipliers.
- Software stack choice changes throughput by several-fold, so benchmark before computing economics.

### Gaps
- No sourced tok/s for 3090/4090 or Apple Silicon; no sourced power draw or electricity price.
- Quantization figures are for HumanEval-class tasks, not long agentic tasks.

## Cost per million tokens: self-hosted vs API vs subscription, and break-even for a solo developer or tiny team

### Takeaway
At solo-developer volume, self-hosting rarely saves money: hosted open-weight models cost about $3/M output, Claude Haiku 5.5 $0.50/M, and subscriptions start at $20/month, while an RTX 5090 amortises to about $180/month. Reasons to self-host are privacy, offline use, control or custom weights.

### Cited Findings
- Claude API, input / cache hit / output per MTok (fetched, official): Fable 5.2 $8 / $0.20 / $40; Opus 5.5 $4 / $0.20 / $20; Sonnet 5.5 $2 / $0.10 / $10; Haiku 5.5 (prompts up to 100k) $0.10 / $0.01 / $0.50, over 100k $0.50 / $0.05 / $2.50. Batch is 50% off. 4.7+ tokenizer yields about 30% more tokens for the same text than older ones. — [Claude pricing](https://platform.claude.com/docs/en/about-claude/pricing)
- Hosted Qwen3.8-27B on OpenRouter about $0.40-0.45 input / $3.00-3.20 output; snapshots range down to $0.15 / $1.88. — [OpenRouter](https://openrouter.ai/qwen/qwen3.8-27b), [pricepertoken](https://pricepertoken.com/pricing-page/model/qwen-qwen3.8-27b)
- Subscriptions (secondary, November 2026): Claude Pro $20/month ($17 annual) including Claude Code; ChatGPT Plus $20 including Codex; Claude Max $100 (5x Pro) and $200 tier; ChatGPT Pro $100/$200/$500; five-hour and weekly limits vary by tier. — [Morph](https://www.morphllm.com/comparisons/claude-code-vs-codex), [wokey.ai](https://wokey.ai/coding-plan-comparison)

### Inferences (own calculations; Qwen3.8-27B 4-bit; output tokens only)
Assumptions, not sourced: 75 tok/s single stream (midpoint of reported 71-84); 425 tok/s at 4 concurrent; 0.7 kW whole-system draw; $0.25/kWh; $6,500 GPU written off over 36 months with no resale and no cost for the host PC.

| Setup | Throughput | Marginal $/M output |
|---|---|---|
| Rented 5090 community $0.69/h, single | 0.27 M/h | $2.56 (fully utilised) |
| Rented 5090 secure $1.39/h, single | 0.27 M/h | $5.15 |
| Rented 5090 community, 4 concurrent | 1.53 M/h | $0.45 |
| Rented 5090 secure, 4 concurrent | 1.53 M/h | $0.91 |
| Rented 2x5090 community $1.38/h, 32 concurrent | 4.74 M/h | $0.29 |
| Owned 5090, electricity only, single | 0.27 M/h | $0.65 |
| Owned 5090, electricity only, 4 concurrent | 1.53 M/h | $0.11 |

- Rented costs assume 100% utilisation. A pod left on 8 h x 22 days costs $121 (community) or $245 (secure) per month regardless of tokens; at 24/7, $504 or $1,015.
- Owned fixed cost: $6,500 / 36 = about $180/month, above a $100 subscription before electricity.
- Break-even, owned single-stream vs hosted Qwen at $3.20: 180 / (3.20 - 0.65) = about 71M output tokens/month, i.e. about 260 GPU-hours of continuous generation (36% duty cycle).
- vs Sonnet 5.5 output $10: 180 / (10 - 0.65) = about 19M output tokens/month (about 70 GPU-hours), but this compares unequal quality.
- vs Haiku 5.5 at $0.50: single-stream electricity ($0.65) already exceeds the API price, so never; at 4 concurrent, 180 / (0.50 - 0.11) = about 460M tokens/month, near 40% of one card's round-the-clock batched capacity (about 1.1B/month).
- A used 3090 would lower the fixed cost to about $20-48/month (from $699-1,725), but its throughput was not sourced, so no break-even is given.
- Agentic coding is input-heavy and API cache reads are very cheap; this output-only comparison ignores input on both sides. Local prefill time on long contexts adds cost and latency to self-hosting.
- Fine-tuned serving: Fireworks-style "base price" serving of a LoRA avoids paying for an idle GPU; Together-style dedicated endpoints bill by the minute. For low volume the former is far cheaper.

### Gaps
- Subscription limits are not expressed in tokens by any source checked here, so no per-million cost for subscriptions can be computed. Official plan pages were not fetched.
- No measured token volume for a typical solo developer was researched.

## Do model provider terms restrict training on outputs (distillation)?

### Takeaway
Yes. Anthropic, OpenAI and Google all prohibit using their outputs or services to develop competing models; open-weight teachers under Apache 2.0 or MIT are the safer route, subject to any extra usage policy.

### Cited Findings
- Anthropic support (fetched): "You can use Claude's Outputs to train models that don't compete with Anthropic's own models" (examples: sentiment analysis, semantic search, anomaly detection). Listed as not allowed: general-purpose chatbots, models designed for open-ended text generation, "Using Outputs as training targets for models", reverse engineering. — [Claude support](https://support.claude.com/en/articles/12326764-can-i-use-my-outputs-to-train-an-ai-model)
- Anthropic Commercial Terms: customer owns Outputs but may not access the Services to build a competing product, including to train competing AI models, without approval. — [Commercial terms](https://www.anthropic.com/legal/commercial-terms)
- OpenAI: may not use Output to develop AI models that compete with OpenAI, except a "Permitted Exception": models primarily to categorise/classify/organise data (not distributed or sold), and fine-tuning within OpenAI's services. — [OpenAI Services Agreement PDF](https://cdn.openai.com/osa/openai-services-agreement.pdf), [Business terms](https://openai.com/policies/business-terms)
- Google Gemini API: may not use the Services to develop models that compete with them, nor attempt to extract or replicate the underlying models (archived May 2024/2025 versions). — [Gemini API terms archive](https://ai.google.dev/gemini-api/terms-archive/terms_05_20_25)

### Inferences
- Training a code-generating model on Claude outputs falls within the listed prohibitions ("training targets", "open-ended text generation") on the plain reading; consumer subscription terms should be assumed at least as restrictive but were not checked. Not legal advice.
- Whether code written with an assistant and later committed to a repository counts as "Outputs used as training targets" when fine-tuning on that repository is an open risk worth flagging; no source addresses it.

### Gaps
- Anthropic and OpenAI consumer (subscription) terms were not fetched. Current in-force Gemini terms not confirmed.
- DeepSeek, Qwen and gpt-oss clauses on using outputs for training were not retrieved (Apache 2.0 / MIT themselves are the licence on weights; check model cards and usage policies).
