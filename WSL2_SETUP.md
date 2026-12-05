# Installation Rapide WSL2 + Pipeline Débruitage

## 🎯 Pour utilisateurs Windows — 3 minutes

### 1. Installer WSL2 (une seule fois)
```powershell
# PowerShell en Admin
wsl --install
# Redémarre Windows
```

### 2. Installer Ubuntu (si pas déjà fait)
```powershell
wsl --install -d Ubuntu-24.04
# Crée user/mot de passe au premier lancement
```

### 3. Dans WSL (terminal Ubuntu) — Copier-coller ce bloc :
```bash
# Mise à jour + dépendances
sudo apt update && sudo apt install -y scilab ffmpeg python3 python3-venv git

# Cloner le projet
git clone https://github.com/TON_USER/denoiser.git
cd denoiser

# Lancer le pipeline complet
./denoise pipeline
```

---

## 📁 Accès aux fichiers Windows depuis WSL

| Cible Windows | Chemin WSL |
|---------------|------------|
| `C:\Users\Toi\Documents` | `/mnt/c/Users/Toi/Documents` |
| `D:\Audio` | `/mnt/d/Audio` |
| Bureau | `/mnt/c/Users/Toi/Desktop` |

**Exemple avec tes fichiers audio :**
```bash
# Tes MP3 sont sur le bureau Windows
./denoise denoiser "/mnt/c/Users/Toi/Desktop/mon_audio.mp3" --methode adaptatif

# Sortie sur le bureau Windows
./denoise denoiser "/mnt/c/Users/Toi/Desktop/mon_audio.mp3" -o "/mnt/c/Users/Toi/Desktop/mon_audio_propre.wav"
```

---

## 🚀 Commandes utiles WSL

```bash
# Vérifier versions
wsl -l -v                    # Liste distros installées
wsl --status                 # Version WSL

# Mettre à jour WSL
wsl --update

# Redémarrer WSL (si bloqué)
wsl --shutdown
# Puis relancer terminal Ubuntu
```

---

## ⚡ Intégration VS Code (recommandé)

1. Installer **WSL Extension** dans VS Code
2. `Ctrl+Shift+P` → `WSL: Connect to Ubuntu`
3. Ouvrir dossier : `/home/tonuser/denoiser`
4. Terminal intégré = WSL natif ✅

---

## 🔧 Dépannage courant

| Problème | Solution |
|----------|----------|
| `scilab: command not found` | `sudo apt update && sudo apt install scilab` |
| `ffmpeg: not found` | `sudo apt install ffmpeg` |
| Permission denied `./denoise` | `chmod +x ./denoise` |
| Audio device pas détecté | Pas grave : on traite des fichiers, pas le micro |
| Lent au premier lancement | Normal : Scilab compile des libs Java au 1er run |

---

## 📋 Résumé : Windows → WSL → Pipeline

```mermaid
graph LR
    A[Windows] -->|wsl --install| B[WSL2 Ubuntu]
    B -->|apt install scilab ffmpeg| C[Environnement prêt]
    C -->|git clone + ./denoise pipeline| D[40 fichiers débruités]
    D -->|/mnt/c/Users/...| E[Fichiers accessibles Windows]
```

**C'est tout.** Une fois WSL installé, l'outil tourne **exactement comme sur Linux natif** — zéro modification du code. 🎉