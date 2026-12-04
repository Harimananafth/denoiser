# Audio Denoising with Scilab — Complete Pipeline

> **Spectral Subtraction with STFT/Overlap-Add** — End-to-end audio denoising: clean signal → add noise at multiple SNRs → transport via Flask API → denoise in Scilab → evaluate (SNR, spectrograms, report).

## 🎯 Objectif

Émettre un son propre, l'enrober de bruit fort (0–20 dB SNR) avec un préfixe bruit-seul de 0,5 s, le transporter via API, le débruiter par **soustraction spectrale** (STFT + overlap-add, α=3, β=0,02, fenêtre de Hann, 50 % recouvrement), et évaluer la qualité (SNR global/segmental, spectrogrammes, rapport Markdown).

## 🏗️ Architecture

```
┌─────────────┐     ┌─────────────┐     ┌─────────────┐     ┌─────────────┐     ┌─────────────┐
│  Clean WAV  │────▶│  + Noise    │────▶│  Flask API  │────▶│  Scilab     │────▶│  Denoised   │
│  data/clean/│     │  data/noisy/│     │  :5000      │     │  STFT/SS    │     │  data/deno/ │
└─────────────┘     └─────────────┘     └─────────────┘     └─────────────┘     └─────────────┘
       │                   │                   │                   │                   │
       ▼                   ▼                   ▼                   ▼                   ▼
   4 test signals    20 noisy files       Upload/Download   spectral_subtraction()  40 outputs
   (speech, tone,     per signal (5 SNR    /upload /download   fixed α=3 + adaptive    (fixed+adaptive)
    chirp, AM)        × 4 signals)         /health /list       α per-frame SNR)
```

**Séparation des responsabilités** : Transport (API) ≠ Traitement signal (Scilab) → développement/test indépendants.

## 📁 Structure du projet

```
calNum/
├── scilab/
│   ├── lib_audio.sci          # I/O audio, bruit, SNR, fenêtrage, framing
│   ├── lib_stft.sci           # STFT/ISTFT OLA, spectral subtraction, Wiener
│   ├── generate_test_signal.sce  # Génère 4 signaux test propres (16 kHz, 3 s)
│   ├── emit_noisy.sce         # Ajoute bruit gaussien @ 0,5,10,15,20 dB + préfixe 0,5s
│   ├── denoise.sce            # Débruitage spectral subtraction (α fixe)
│   ├── denoise_adaptive.sce   # Débruitage α adaptatif par trame (SNR-dependent)
│   ├── evaluate.sce           # SNR global/segmental, spectrogrammes CSV, rapport MD
│   └── run_pipeline.sce       # Orchestrateur complet (lance tout en séquence)
├── api/
│   ├── app.py                 # Flask: POST /upload, GET /download/<id>, GET /health
│   ├── requirements.txt       # flask>=3.0, werkzeug>=3.0
│   └── venv/                  # Environnement virtuel Python (gitignored)
├── data/
│   ├── clean/                 # Signaux propres (source)
│   ├── noisy/                 # Signaux bruités générés (+ _clean_ref.wav)
│   └── denoised/              # Sorties débruitées
├── results/
│   ├── snr_table.csv          # Métriques: fichier, SNR_cible, SNR_bruité, SNR_débruité, amélioration, méthode
│   ├── report.md              # Rapport complet avec tableau, analyse par SNR, spectrogrammes
│   └── spectrograms/          # CSV spectrogrammes (freq, temps, magnitude dB)
└── README.md                  # Ce fichier
```

## ⚙️ Paramètres clés

| Paramètre | Valeur | Description |
|-----------|--------|-------------|
| `fs` | 16000 Hz | Fréquence d'échantillonnage |
| `N` | 1024 | Taille FFT (~64 ms) |
| `hop` | 512 | Pas (50 % recouvrement) |
| `window` | Hann | Fenêtre COLA-compliant |
| `α (alpha)` | 3.0 (fixe) / adaptatif 1–6 | Sur-soustraction |
| `β (beta)` | 0.02 | Plancher spectral (anti-bruit musical) |
| `noise_prefix` | 0.5 s | Segment bruit-seul pour profilage |
| Target SNR | 0, 5, 10, 15, 20 dB | Niveaux de bruit testés |

## 🔬 Algorithme : Soustraction Spectrale (STFT + OLA)

Pour chaque trame `t` et fréquence `f` :

```
Y(f,t) = |X(f,t)|²                    # Spectre de puissance bruité
Pn(f)  = mean(Y(f, 1:N_noise_frames)) # Profil bruit (moyenne préfixe)

S_est(f,t) = max( Y(f,t) - α·Pn(f), β·Pn(f) )  # Sur-soustraction + plancher
G(f,t)     = √( S_est(f,t) / (Y(f,t) + ε) )    # Gain type Wiener [0,1]
X̂(f,t)     = G(f,t) · X(f,t)                  # Applique gain, garde phase
```

**Reconstruction** : ISTFT par overlap-add avec normalisation COLA (somme fenêtres = 1).

**Adaptatif** : `α(t)` varie avec SNR a-posteriori par trame (Berouti et al. 1979) :
- SNR ≤ -5 dB → α = 6 (max)
- -5 < SNR < 20 dB → α linéaire décroissant
- SNR ≥ 20 dB → α = 1 (min)

## 🚀 Démarrage rapide

### Prérequis
- **Scilab** 6.1+ (`sudo apt install scilab` ou `snap install scilab`)
- **Python** 3.8+ + `venv`
- **ffmpeg** (optionnel, pour MP3/FLAC/OGG/M4A/AAC/WMA/AIFF) : `sudo apt install ffmpeg`

### Pipeline batch complet (ligne de commande)

```bash
# Terminal 1 : API Flask (optionnel, pour transport)
cd /home/snowman/Dev/calNum/api
python3 -m venv venv
./venv/bin/pip install -r requirements.txt
./venv/bin/python app.py

# Terminal 2 : Pipeline Scilab
cd /home/snowman/Dev/calNum/scilab
scilab -nw -f run_pipeline.sce

# Résultats
cat results/snr_table.csv
cat results/report.md
```

Le pipeline execute :
1. **generate_test_signal.sce** → 4 signaux propres dans `data/clean/`
2. **emit_noisy.sce** → 20 fichiers bruités (5 SNR × 4 signaux) dans `data/noisy/`
3. **denoise.sce** → 20 fichiers débruités (α fixe) dans `data/denoised/`
4. **denoise_adaptive.sce** → 20 fichiers débruités (α adaptatif) dans `data/denoised/`
5. **evaluate.sce** → Métriques SNR + rapport Markdown dans `results/`

## 🎵 Utiliser vos propres fichiers audio

### Formats supportés
- **Natif** : WAV (`.wav`, `.wave`)
- **Via ffmpeg** : MP3, FLAC, OGG, M4A, AAC, WMA, AIFF, etc.

### Option A : Vous avez des fichiers PROPRES (pipeline complet)
```bash
# 1. Placez vos fichiers audio propres dans data/clean/
cp vos_fichiers/*.{wav,mp3,flac,ogg,m4a} /home/snowman/Dev/calNum/scilab/data/clean/

# 2. Lancez le pipeline complet (génère bruit + débruite + évalue)
cd /home/snowman/Dev/calNum/scilab
scilab -nw -f run_pipeline.sce
```

### Option B : Vous avez des fichiers DÉJÀ BRUITÉS (débruitage direct)
```bash
# 1. Placez vos fichiers bruités dans data/noisy/
cp vos_fichiers_bruites/*.{wav,mp3,flac,ogg,m4a} /home/snowman/Dev/calNum/scilab/data/noisy/

# 2. Méthode fixe (α=3)
scilab -nw -f denoise.sce

# 3. Méthode adaptative (recommandé pour parole)
scilab -nw -f denoise_adaptive.sce

# Résultat dans data/denoised/
```

**Note** : Les signaux doivent être assez longs (>1 s) pour avoir ≥10 trames de bruit pur (estimation profil sur 0,5s).

## 🔧 Scripts principaux (détail)

| Script | Rôle | Sorties |
|--------|------|---------|
| `generate_test_signal.sce` | 4 signaux synthétiques (chirp parole, multi-ton, chirp linéaire, AM) | `data/clean/*.wav` |
| `emit_noisy.sce` | Ajoute bruit gaussien + préfixe 0,5s bruit-seul @ 5 SNR | `data/noisy/*_snr{X}.wav`, `*_clean_ref.wav` |
| `denoise.sce` | Spectral subtraction α=3 fixe | `data/denoised/*_denoised_fixed.wav` |
| `denoise_adaptive.sce` | α adaptatif par trame (Berouti) | `data/denoised/*_denoised_adaptive.wav` |
| `evaluate.sce` | SNR, segmental SNR, spectrogrammes CSV, rapport MD | `results/` |
| `run_pipeline.sce` | Lance tout séquentiellement | Pipeline complet |

## 📡 API Flask — Endpoints

| Méthode | Endpoint | Description |
|---------|----------|-------------|
| `GET` | `/health` | Health check |
| `POST` | `/upload` | Upload WAV (form `file`), retourne `file_id` + `download_url` |
| `GET` | `/download/<id>` | Télécharge fichier par ID |
| `GET` | `/list` | Liste fichiers uploadés |
| `DELETE` | `/delete/<id>` | Supprime fichier |

**Exemple curl** :
```bash
curl -F "file=@data/noisy/test_chirp_snr5.wav" http://localhost:5000/upload
# → {"file_id":"...","download_url":"/download/..."}
curl http://localhost:5000/download/<file_id> -o denoised.wav
```

## 📊 Exemple de résultats (signaux test synthétiques)

| SNR entrée | Amélioration globale | Amélioration segmentale | Note |
|------------|---------------------|------------------------|------|
| **0 dB** | **+10.1 dB** | **+11.1 dB** | Adaptive best |
| **5 dB** | **+9.0 dB** | **+10.8 dB** | Adaptive best |
| **10 dB** | **+6.7 dB** | **+10.0 dB** | Comparable |
| **15 dB** | **+3.6 dB** | **+8.7 dB** | Comparable |
| **20 dB** | +0.3 dB | +7.2 dB | Retours décroissants |

> **40 configurations testées** : 4 signaux × 5 SNR × 2 méthodes (fixe/adaptative)

## 📚 Références algorithmiques

1. **Boll, S. (1979)** — "Suppression of acoustic noise in speech using spectral subtraction" *IEEE ASSP*
2. **Berouti, Schwartz, Makhoul (1979)** — "Enhancement of speech corrupted by acoustic noise" *ICASSP* (α adaptatif)
3. **Stanford CCRMA** — [Overlap-Add STFT Processing](https://ccrma.stanford.edu/~jos/sasp/Overlap_Add_OLA_STFT_Processing.html) (COLA)
4. **AllAboutCircuits** — [Spectral Subtraction in Scilab](https://www.allaboutcircuits.com/technical-articles/audio-processing-in-scilab-how-to-implement-spectrum-subtraction/)
5. **Classical Speech Enhancement** — [Spectral Subtraction avec α/β](https://abhipray.com/posts/sigproc/classic_speech_enhancement/spectral_subtraction/)

## ⚠️ Limitations connues

| Limitation | Cause | Mitigation future |
|------------|-------|-------------------|
| **Bruit musical résiduel** | Plancher spectral β crée tons isolés | β adaptatif, post-filtrage médian |
| **Distorsion parole à bas SNR** | Sur-soustraction supprime composantes voix | α adaptatif + détection d'activité vocale (VAD) |
| **Bruit non-stationnaire** | Profil bruit figé sur préfixe | Mise à jour profil continu (VAD + EMA) |
| **Temps réel** | Traitement par fichier complet | Overlap-save / buffer circulaire |

## 🔮 Améliorations prévues

- [ ] Filtre de Wiener complet (gain optimal MMSE)
- [ ] VAD pour mise à jour adaptative du profil bruit
- [ ] Comparaison **RNNoise** / **DeepFilterNet** (Python) en benchmark
- [ ] Métriques perceptuelles : PESQ, STOI, MOS
- [ ] Version temps réel (overlap-save, latence < 20 ms)

## 📝 Licence

Usage éducatif / recherche. Basé sur algorithmes domaine public (Boll 1979, Berouti 1979).

---

**Auteur** : Pipeline Scilab/Flask pour débruitage audio par soustraction spectrale  
**Date** : Décembre 2026  
**Environnement testé** : Scilab 2024.1 (branch), Python 3.14, Ubuntu 24.04