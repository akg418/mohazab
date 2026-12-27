# Score

`score(text)` is a logistic regression over hashed character n-grams: experimental, opt-in, Arabic and English.

## Method

1. Replace links, @names and `&entities;` with a space. Scan and fold as in [ALGORITHM.md](ALGORITHM.md).
2. Split into words: at most 300, 40 letters each, runs of 3+ equal letters cut to 2.
3. Features, each counted once: all 2 to 5-grams of `<word>`, `=word`, and `previous word`.
4. Hash each with 32-bit FNV-1a over code points; the top 16 bits pick one of 65,536 weights.
5. `1 / (1 + exp(-(bias + scale * sum / sqrt(n))))`, rounded to 4 decimals. No words gives 0.

`data/score.bin` holds `scale` and `bias` (little-endian float64), then the weights (int8).

## Training data

| Source | Licence |
|---|---|
| [Egyptian Arabic hate speech](https://huggingface.co/datasets/IbrahimAmin/egyptian-arabic-hate-speech) | MIT |
| [NLP-09 Arabic toxicity](https://huggingface.co/datasets/AL-mozahem/NLP-09-Arabic-Toxicity-Data) | MIT |
| [OMCD, Moroccan Darija](https://huggingface.co/datasets/asas-ai/Moroccan_Darija_Offensive_Language_Detection_Dataset) | CC BY 4.0 |
| [MLMA](https://huggingface.co/datasets/nedjmaou/MLMA_hate_speech), Arabic part | MIT |
| [HateXplain](https://github.com/hate-alert/HateXplain) | MIT |
| [Davidson et al.](https://github.com/t-davidson/hate-speech-and-offensive-language) | MIT |
| [Civil Comments](https://huggingface.co/datasets/google/civil_comments), validation and test parts | CC0 |
| [Tatoeba](https://tatoeba.org) sentences, as clean text | CC BY 2.0 FR |

Also half of the Quran's verses, and neutral sentences that name identities ("my neighbour is Muslim"), all as clean text. None of the texts is included in this repository. To train on your own data: `scripts/train-score.py`.

## Results

Up to 4,000 texts each, with exact training duplicates removed. The first ten datasets were never trained on; the rest are held-out parts of training sources. Precision, recall and clean flagged are at `score > 0.8`.

| Dataset | AUC | Precision | Recall | Clean flagged |
|---|---|---|---|---|
| TextDetox, English | .953 | 99% | 58% | 0.5% |
| OffensEval 2020, Arabic | .848 | 73% | 45% | 4.1% |
| OLID, English | .803 | 83% | 24% | 2.5% |
| L-HSAB, Levantine | .791 | 84% | 32% | 3.6% |
| MPOLD, Arabic | .760 | 57% | 20% | 3.0% |
| DziriOFN, Algerian | .733 | 89% | 11% | 1.2% |
| T-HSAB, Tunisian | .730 | 71% | 32% | 7.4% |
| OSACT, Arabic | .730 | 74% | 20% | 4.0% |
| TextDetox, Arabic | .729 | 83% | 31% | 6.3% |
| YouTube comments, Arabic | .728 | 55% | 33% | 8.9% |
| Civil Comments | .935 | 99% | 41% | 0.5% |
| Tatoeba, Arabic / English | | | | 0.07% / 0.27% |
| Quran verses | | | | 0.03% |
| Neutral identity sentences (200) | | | | 0% |

## Limits

- **Arabizi does not work:** AUC .50 and .58 on two datasets, close to guessing.
- It learned from labels people disagree on, and carries their biases, including about dialects and groups of people. The identity test uses simple sentences with names the model also saw in training, so it does not prove fairness.
- It does not understand sarcasm, quotation or context.
- The word filter is far more precise on Arabic. Use the score to order a review queue, not to block or ban.
