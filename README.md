# Audio Denoising with Scilab — Complete Pipeline

> **Spectral Subtraction with STFT/Overlap-Add** — End-to-end audio denoising: clean signal → add noise at multiple SNRs → transport via Flask API → denoise in Scilab → evaluate (SNR, spectrograms, report).

---

## 🎯 En une phrase : **Ça fait quoi ?**

**Cette application enlève le bruit de fond de vos fichiers audio** (MP3, WAV, FLAC, OGG, M4A, etc.) et vous rend une version propre.

```
Votre fichier bruité (vent, ventilateur, rue, souffle micro...)
         │
         ▼
┌─────────────────────────────────────────────┐
│  ./denoise denoiser mon_fichier.mp3        │  ← SEULE COMMANDE À RETENIR
└─────────────────────────────────────────────┘
         │
         ▼
Votre fichier propre (même nom + _denoised_adaptatif.wav)
```

---

## 🏗️ Architecture — À quoi sert chaque pièce ?

```
┌──────────────┐     ┌──────────────┐     ┌──────────────┐     ┌──────────────┐
│   Vos fichiers   │     │   Python     │     │   Scilab     │     │   ffmpeg     │
│   audio          │────▶│   (CLI)      │────▶│   (Traitement)│────▶│   (Conversion)│
│   (MP3,WAV,etc)  │     │   ./denoise  │     │   STFT/SS    │     │   MP3→WAV    │
└──────────────┘     └──────────────┘     └──────────────┘     └──────────────┘
        │                    │                    │                    │
        ▼                    ▼                    ▼                    ▼
   Entrée utilisateur  Interface terminal    Algorithme maths    Format universel
   "Je veux débruiter" "Belle, simple, FR"   Soustraction        "Scilab ne lit
                                               spectrale           que le WAV"
```

| Composant | Rôle | Pourquoi c'est là |
|-----------|------|-------------------|
| **Scilab** | Le **cerveau** : fait les maths (STFT, soustraction spectrale, ISTFT) | Langage scientifique, matrices natives, STFT/OLA facile |
| **Python (cli.py)** | L'**interface** : CLI belle, gère ffmpeg, lance Scilab | `rich`/`click` pour UI terminal, `subprocess` pour orchestrer |
| **ffmpeg** | Le **traducteur** : convertit MP3/FLAC/OGG/M4A → WAV | Scilab ne lit que le WAV natif |
| **Flask (API)** | Le **transport** : upload/download entre machines | Optionnel — utile si Scilab tourne sur un serveur distant |

> **Séparation clé** : Transport (API) ≠ Traitement signal (Scilab) → développement/test indépendants.

---

## 📁 Structure du projet

```
denoiser/
├── scilab/
│   ├── lib_audio.sci          # I/O audio, bruit, SNR, fenêtrage, framing, conversion ffmpeg
│   ├── lib_stft.sci           # STFT/ISTFT OLA, spectral subtraction (fixe/adaptative/Wiener)
│   ├── generate_test_signal.sce  # Génère 4 signaux test propres (16 kHz, 3 s)
│   ├── emit_noisy.sce         # Ajoute bruit gaussien @ 0,5,10,15,20 dB + préfixe 0,5s
│   ├── denoise.sce            # Débruitage batch α=3 fixe
│   ├── denoise_adaptive.sce   # Débruitage batch α adaptatif par trame (SNR-dependent)
│   ├── evaluate.sce           # SNR global/segmental, spectrogrammes CSV, rapport MD
│   └── run_pipeline.sce       # Orchestrateur complet (lance tout en séquence)
├── api/
│   ├── app.py                 # Flask: POST /upload, GET /download/<id>, GET /health
│   ├── requirements.txt       # flask>=3.0, werkzeug>=3.0
│   └── venv/                  # Environnement virtuel Python (gitignored)
├── data/
│   ├── clean/                 # Signaux propres (source pour pipeline test)
│   ├── noisy/                 # Signaux bruités générés (+ _clean_ref.wav)
│   └── denoised/              # Sorties débruitées (VOS résultats ici !)
├── results/
│   ├── snr_table.csv          # Métriques: fichier, SNR_cible, SNR_bruité, SNR_débruité, amélioration
│   ├── report.md              # Rapport complet avec tableau, analyse par SNR, spectrogrammes
│   └── spectrograms/          # CSV spectrogrammes (freq, temps, magnitude dB)
├── denoise                    # 🎯 CLI principal (wrapper bash → Python cli.py)
├── cli.py                     # CLI Python (rich + click) — TOUTE L'INTERFACE EST LÀ
├── WSL2_SETUP.md              # Guide installation Windows via WSL2
├── AUDIT.md                   # Audit technique complet du projet
├── .gitignore
└── README.md                  # Ce fichier
```

---

## ⚙️ Paramètres clés

| Paramètre | Valeur | Description |
|-----------|--------|-------------|
| `fs` | 16000 Hz | Fréquence d'échantillonnage (standard voix) |
| `N` | 1024 | Taille FFT (~64 ms, résolution ~15.6 Hz) |
| `hop` | 512 | Pas (50 % recouvrement = COLA parfait) |
| `window` | Hann | Fenêtre COLA-compliant pour OLA sans artefacts |
| `α (alpha)` | 3.0 (fixe) / adaptatif 1–6 | Sur-soustraction : plus le bruit est fort, plus α augmente |
| `β (beta)` | 0.02 | Plancher spectral (anti-bruit musical résiduel) |
| `noise_prefix` | 0.5 s | Segment bruit-seul au début pour "apprendre" le bruit |
| Target SNR | 0, 5, 10, 15, 20 dB | Niveaux de bruit pour les tests synthétiques |

---

## 🔬 L'algorithme : Soustraction Spectrale (simplifié)

```
1. Ton audio → découpage en trames de 64ms (chevauchées 50%)
         │
         ▼
2. Chaque trame → FFT → spectre de puissance |X|²
         │
         ▼
3. Les 0.5 premières secondes = "profil du bruit" (moyenne)
         │
         ▼
4. Pour chaque fréquence : signal_propre = max(bruité - α×bruit, β×bruit)
         │
         ▼
5. Gain type Wiener appliqué, phase conservée
         │
         ▼
6. IFFT + Overlap-Add → signal temporel propre
```

**Adaptatif** : `α` change par trame selon le SNR local (Berouti 1979) :
- SNR ≤ -5 dB → α = 6 (bruit très fort, on soustrait fort)
- -5 < SNR < 20 dB → α décroît linéairement
- SNR ≥ 20 dB → α = 1 (peu de bruit, on touche peu)

---

## 🚀 Installation & Démarrage Rapide

### 🐧 Linux (Ubuntu/Debian/Mint/Arch/etc.)

```bash
# 1. Dépendances système (une seule fois)
sudo apt update && sudo apt install -y scilab ffmpeg python3 python3-venv git

# 2. Cloner & lancer
git clone <votre-repo> denoiser
cd denoiser
./denoise pipeline          # Test complet (génère + bruit + débruit + évalue)
# OU pour VOTRE fichier :
./denoise denoiser mon_audio.mp3
```

### 🪟 Windows (via WSL2 — recommandé)

```powershell
# 1. Une seule fois (PowerShell Admin)
wsl --install
# Redémarrer Windows

# 2. Dans terminal Ubuntu (WSL)
sudo apt update && sudo apt install -y scilab ffmpeg python3 python3-venv git
git clone <votre-repo> denoiser
cd denoiser
./denoise pipeline
```

> 📖 **Guide détaillé Windows** : voir [`WSL2_SETUP.md`](WSL2_SETUP.md) — accès fichiers Windows via `/mnt/c/Users/...`, intégration VS Code, dépannage.

### ✅ Vérifier l'installation

```bash
./denoise docteur
# Doit afficher : ✓ Scilab, ✓ ffmpeg, ✓ Python venv, ✓ Fichiers source
```

---

## 🎮 Utilisation — CLI `./denoise` (TOUT est là)

### Commande principale (celle que vous utiliserez 99% du temps)

```bash
./denoise denoiser MON_FICHIER.mp3
# Ou avec options :
./denoise denoiser mon_audio.mp3 --methode adaptatif -o sortie_propre.wav
```

### Toutes les commandes

```bash
./denoise                    # 📖 Accueil + liste commandes
./denoise guide              # 📖 Guide complet (10 sections illustrées)
./denoise pipeline           # 🚀 Pipeline COMPLET (test synthétique : générer → bruit → débruiter → évaluer)
./denoise denoiser fichier.mp3  # 🎧 VOTRE FICHIER : débruiter un fichier unique
./denoise denoiser-lot       # 🎧 Débruiter TOUS les fichiers de data/noisy/
./denoise generer            # 🎼 Générer signaux test synthétiques (pour pipeline)
./denoise ajouter-bruit      # 🔊 Ajouter bruit aux fichiers propres (pour pipeline)
./denoise evaluer            # 📊 Évaluer résultats (SNR, spectrogrammes, rapport)
./denoise api                # 🌐 Lancer serveur Flask API (optionnel, pour transport distant)
./denoise statut             # 📋 État projet + arborescence + stats
./denoise docteur            # 🏥 Vérifier dépendances (Scilab, ffmpeg, Python)
./denoise nettoyer           # 🗑️ Supprimer fichiers générés (garde le code)
```

### Options utiles

```bash
# Pipeline rapide (sans régénérer signaux, α fixe seulement)
./denoise pipeline --skip-generer --methode fixe

# Fichier unique — méthodes :
./denoise denoiser mon_audio.mp3 --methode adaptatif    # Recommandé parole (défaut)
./denoise denoiser mon_audio.mp3 --methode fixe         # α=3 constant
./denoise denoiser mon_audio.mp3 --methode wiener       # Filtre Wiener optimal

# Débruitage lot
./denoise denoiser-lot --methode adaptatif
./denoise denoiser-lot --methode fixe

# Nettoyage sans confirmation
./denoise nettoyer --force
```

---

## 🎵 Utiliser VOS fichiers audio

### Formats supportés

| Natif | Via ffmpeg (auto) |
|-------|-------------------|
| WAV (`.wav`, `.wave`) | MP3, FLAC, OGG, M4A, AAC, WMA, AIFF, AIF |

### Cas A : Vous avez des fichiers PROPRES → test complet
```bash
cp vos_fichiers/*.{wav,mp3,flac,ogg,m4a} scilab/data/clean/
./denoise pipeline
# → Génère bruit + débruite (fixe+adaptatif) + évalue automatiquement
```

### Cas B : Vous avez des fichiers DÉJÀ BRUITÉS → débruitage direct
```bash
cp vos_fichiers_bruites/*.{wav,mp3,flac,ogg,m4a} scilab/data/noisy/
./denoise denoiser-lot --methode adaptatif   # Recommandé pour parole
./denoise denoiser-lot --methode fixe        # α=3 constant
# Résultats dans scilab/data/denoised/
```

### Cas C : Un seul fichier à débruiter
```bash
./denoise denoiser mon_audio.mp3 --methode adaptatif
./denoise denoiser mon_audio.wav -o sortie_propre.wav
```

> **Note** : Signaux >1 s recommandés (≥10 trames de bruit pur pour estimation profil 0,5s).

---

## 📊 Pipeline vs Dénuteur Unique — Quelle différence ?

| | **Pipeline** (`./denoise pipeline`) | **Dénuteur unique** (`./denoise denoiser fichier.mp3`) |
|--|--|--|
| **But** | **Test/validation** de l'algorithme | **Usage réel** : votre audio |
| **Entrée** | Signaux synthétiques générés | VOS fichiers |
| **Processus** | 1. Génère 4 sons test<br>2. Ajoute bruit contrôlé (5 niveaux)<br>3. Débruite (2 méthodes)<br>4. Mesure qualité (SNR, rapport) | 1. Convertit si MP3/FLAC<br>2. Apprend bruit sur 0.5s<br>3. Enlève bruit adaptatif<br>4. Sortie WAV propre |
| **Sortie** | 40 fichiers test + `results/report.md` + métriques CSV | 1 fichier propre dans `data/denoised/` ou `-o` |
| **Pour qui** | Développeurs, chercheurs, validation | **VOUS** (utilisateur final) |

> **En résumé** : Le pipeline prouve que ça marche. `denoiser` s'en sert pour VOS fichiers.

---

## 📡 API Flask — Endpoints (optionnel)

L'API sert au **transport de fichiers** entre machines (client ↔ serveur Scilab). **Inutile en local.**

```bash
# Terminal 1 : Lancer API
./denoise api

# Terminal 2 : Upload fichier
curl -F "file=@scilab/data/noisy/test_chirp_snr5.wav" http://localhost:5000/upload
# → {"file_id":"...","download_url":"/download/..."}

# Télécharger résultat (après traitement Scilab côté serveur)
curl http://localhost:5000/download/<file_id> -o denoised.wav
```

| Méthode | Endpoint | Description |
|---------|----------|-------------|
| `GET` | `/health` | Health check |
| `POST` | `/upload` | Upload WAV → retourne `file_id` + `download_url` |
| `GET` | `/download/<id>` | Télécharge fichier par ID |
| `GET` | `/list` | Liste fichiers uploadés |
| `DELETE` | `/delete/<id>` | Supprime fichier |

---

## 📊 Résultats d'évaluation (signaux test synthétiques)

| SNR entrée | Amélioration globale | Amélioration segmentale | Meilleure méthode |
|------------|---------------------|------------------------|-------------------|
| **0 dB** | **+10.1 dB** | **+11.1 dB** | Adaptive |
| **5 dB** | **+9.0 dB** | **+10.8 dB** | Adaptive |
| **10 dB** | **+6.7 dB** | **+10.0 dB** | Comparable |
| **15 dB** | **+3.6 dB** | **+8.7 dB** | Comparable |
| **20 dB** | +0.3 dB | +7.2 dB | Retours décroissants |

> **40 configurations testées** : 4 signaux × 5 SNR × 2 méthodes (fixe/adaptative)

Sorties générées dans `results/` :
- `snr_table.csv` — Tableau complet métriques
- `report.md` — Rapport Markdown avec analyse
- `spectrograms/` — CSV spectrogrammes (freq, temps, dB)

---

## 📚 Références algorithmiques

1. **Boll, S. (1979)** — "Suppression of acoustic noise in speech using spectral subtraction" *IEEE ASSP*
2. **Berouti, Schwartz, Makhoul (1979)** — "Enhancement of speech corrupted by acoustic noise" *ICASSP* (α adaptatif)
3. **Stanford CCRMA** — [Overlap-Add STFT Processing](https://ccrma.stanford.edu/~jos/sasp/Overlap_Add_OLA_STFT_Processing.html) (COLA)
4. **AllAboutCircuits** — [Spectral Subtraction in Scilab](https://www.allaboutcircuits.com/technical-articles/audio-processing-in-scilab-how-to-implement-spectrum-subtraction/)
5. **Classical Speech Enhancement** — [Spectral Subtraction avec α/β](https://abhipray.com/posts/sigproc/classic_speech_enhancement/spectral_subtraction/)

---

## ⚠️ Limitations connues

| Limitation | Cause | Mitigation future |
|------------|-------|-------------------|
| **Bruit musical résiduel** | Plancher spectral β crée tons isolés | β adaptatif, post-filtrage médian |
| **Distorsion parole à bas SNR** | Sur-soustraction supprime composantes voix | α adaptatif + détection activité vocale (VAD) |
| **Bruit non-stationnaire** | Profil bruit figé sur préfixe 0.5s | Mise à jour profil continu (VAD + EMA) |
| **Pas temps réel** | Traitement par fichier complet | Overlap-save / buffer circulaire |

---

## 🔮 Améliorations prévues

- [ ] Filtre de Wiener complet (gain optimal MMSE) — déjà dans `lib_stft.sci`
- [ ] VAD pour mise à jour adaptative du profil bruit
- [ ] Comparaison **RNNoise** / **DeepFilterNet** (Python) en benchmark
- [ ] Métriques perceptuelles : PESQ, STOI, MOS
- [ ] Version temps réel (overlap-save, latence < 20 ms)

---

## 📝 Licence

Usage éducatif / recherche. Basé sur algorithmes domaine public (Boll 1979, Berouti 1979).

---

**Auteur** : Pipeline Scilab/Flask pour débruitage audio par soustraction spectrale  
**Date** : Décembre 2026  
**Environnement testé** : Scilab 2024.1 (branch), Python 3.14, Ubuntu 24.04, WSL2 Windows 11