#!/usr/bin/env python3
"""
CLI Débruitage Audio — Interface terminal belle pour le pipeline Scilab/Flask.

Usage:
    python cli.py --help                    # Afficher l'aide
    python cli.py pipeline                  # Lancer pipeline complet (propre → bruit → débruitage → évaluation)
    python cli.py denoiser fichier.wav      # Débruiter un fichier unique
    python cli.py api                       # Démarrer serveur Flask API
    python cli.py generer                   # Générer signaux test
    python cli.py ajouter-bruit             # Ajouter bruit aux fichiers propres
    python cli.py evaluer                   # Évaluer résultats débruitage
    python cli.py statut                    # Afficher statut projet
"""

import os
import sys
import subprocess
import shutil
import time
from pathlib import Path
from typing import Optional, List

import click
from rich.console import Console
from rich.table import Table
from rich.panel import Panel
from rich.progress import Progress, SpinnerColumn, TextColumn, BarColumn, TimeElapsedColumn
from rich.prompt import Prompt, Confirm, IntPrompt
from rich.text import Text
from rich.columns import Columns
from rich.align import Align
from rich.rule import Rule

console = Console()

# ─── Chemins ─────────────────────────────────────────────────────────────────────
ROOT = Path(__file__).parent
SCILAB_DIR = ROOT / "scilab"
API_DIR = ROOT / "api"
DATA_DIR = SCILAB_DIR / "data"
CLEAN_DIR = DATA_DIR / "clean"
NOISY_DIR = DATA_DIR / "noisy"
DENOISED_DIR = DATA_DIR / "denoised"
RESULTS_DIR = SCILAB_DIR / "results"

# ─── Fonctions utilitaires ──────────────────────────────────────────────────────

def cleanup_scilab_zombies():
    """Nettoie les processus Scilab zombies qui pourraient bloquer.

    Note: pkill depuis subprocess Python a des problèmes de permissions.
    On utilise une approche plus douce : on liste les processus et on laisse
    l'utilisateur les gérer manuellement si nécessaire.
    """
    try:
        result = subprocess.run(["pgrep", "-f", "scilab"], capture_output=True, text=True)
        if result.returncode == 0 and result.stdout.strip():
            pids = result.stdout.strip().split('\n')
            print_warning(f"Processus Scilab détectés (PID: {', '.join(pids)}) — risque de blocage !")
            print_info("Tuez-les manuellement si besoin : [bold]pkill -9 -f scilab[/bold]")
    except Exception:
        pass


def run_scilab(script: str, args: List[str] = None, cwd: Path = None, output_file: str = None, timeout: int = 60) -> subprocess.CompletedProcess:
    """Exécute un script Scilab en mode sans fenêtre.

    NE PAS attendre la fin du processus Java (JVM shutdown lent).
    Si output_file donné : surveille l'apparition du fichier et retourne dès qu'il existe.
    Sinon : attend timeout secondes max.
    """
    cmd = ["scilab", "-nw", "-f", script]
    if args:
        cmd.extend(args)

    proc = subprocess.Popen(cmd, cwd=cwd or SCILAB_DIR)

    # Si fichier de sortie attendu, surveiller son apparition
    if output_file:
        out_path = Path(output_file)
        start = time.time()
        while time.time() - start < timeout:
            if out_path.exists() and out_path.stat().st_size > 0:
                # Fichier créé avec contenu -> succès, ne pas attendre JVM shutdown
                return subprocess.CompletedProcess(cmd, 0, "", "")
            time.sleep(0.5)
        # Timeout : fichier pas créé
        proc.kill()
        return subprocess.CompletedProcess(cmd, -1, "", f"Timeout: fichier {output_file} non créé")

    # Pas de fichier à surveiller : attendre timeout max
    try:
        proc.wait(timeout=timeout)
        return subprocess.CompletedProcess(cmd, proc.returncode, "", "")
    except subprocess.TimeoutExpired:
        proc.kill()
        return subprocess.CompletedProcess(cmd, -1, "", f"Timeout après {timeout}s")


def run_python(script: str, args: List[str] = None, cwd: Path = None) -> subprocess.CompletedProcess:
    """Exécute un script Python avec l'environnement virtuel."""
    venv_python = API_DIR / "venv" / "bin" / "python"
    if not venv_python.exists():
        venv_python = Path(sys.executable)
    cmd = [str(venv_python), script]
    if args:
        cmd.extend(args)
    return subprocess.run(cmd, cwd=cwd or API_DIR, capture_output=True, text=True)


def check_scilab() -> bool:
    """Vérifie si Scilab est installé."""
    return shutil.which("scilab") is not None


def check_ffmpeg() -> bool:
    """Vérifie si ffmpeg est installé."""
    return shutil.which("ffmpeg") is not None


def print_header(title: str, subtitle: str = None):
    """Affiche un en-tête stylé."""
    console.print()
    console.print(Rule(f"[bold cyan]{title}[/bold cyan]", style="cyan"))
    if subtitle:
        console.print(f"[dim]{subtitle}[/dim]")
    console.print()


def print_success(message: str):
    console.print(f"[green]✓[/green] {message}")


def print_warning(message: str):
    console.print(f"[yellow]⚠[/yellow] {message}")


def print_error(message: str):
    console.print(f"[red]✗[/red] {message}")


def print_info(message: str):
    console.print(f"[cyan]ℹ[/cyan] {message}")


def show_file_tree(path: Path, max_depth: int = 3, prefix: str = ""):
    """Affiche l'arborescence des fichiers."""
    if not path.exists():
        console.print(f"[dim]{prefix}└── (vide)[/dim]")
        return

    items = sorted(path.iterdir(), key=lambda x: (not x.is_dir(), x.name.lower()))
    for i, item in enumerate(items):
        is_last = i == len(items) - 1
        connector = "└── " if is_last else "├── "
        new_prefix = prefix + ("    " if is_last else "│   ")

        if item.is_dir():
            console.print(f"{prefix}{connector}[bold blue]{item.name}/[/bold blue]")
            if max_depth > 1:
                show_file_tree(item, max_depth - 1, new_prefix)
        else:
            size = item.stat().st_size
            size_str = f" ({size/1024:.1f} KB)" if size > 1024 else f" ({size} B)"
            console.print(f"{prefix}{connector}{item.name}[dim]{size_str}[/dim]")


# ─── Commandes ──────────────────────────────────────────────────────────────────

@click.group(invoke_without_command=True)
@click.pass_context
def cli(ctx):
    """🎵 Pipeline Débruitage Audio — CLI belle pour traitement audio Scilab/Flask."""
    if ctx.invoked_subcommand is None:
        show_welcome()


def show_welcome():
    """Affiche l'écran d'accueil avec démarrage rapide."""
    console.print()
    console.print(Panel.fit(
        Align.center(
            "[bold cyan]🎵 Pipeline Débruitage Audio[/bold cyan]\n"
            "[dim]Soustraction Spectrale avec STFT/Overlap-Add[/dim]\n\n"
            "[green]Scilab[/green] • [blue]Flask[/blue] • [magenta]ffmpeg[/magenta]"
        ),
        border_style="cyan",
        padding=(1, 4)
    ))

    # Tableau commandes rapides
    table = Table(show_header=True, header_style="bold cyan", box=None)
    table.add_column("Commande", style="bold green", width=25)
    table.add_column("Description", style="white")

    commands = [
        ("pipeline", "Lancer pipeline complet : générer → bruit → débruiter → évaluer"),
        ("denoiser <fichier>", "Débruiter un fichier audio (tout format)"),
        ("api", "Démarrer serveur Flask API pour transport fichiers"),
        ("generer", "Générer signaux test synthétiques"),
        ("ajouter-bruit", "Ajouter bruit aux fichiers propres à plusieurs SNR"),
        ("evaluer", "Évaluer résultats débruitage (SNR, spectrogrammes, rapport)"),
        ("statut", "Afficher statut projet et arborescence"),
        ("nettoyer", "Supprimer tous les fichiers générés"),
        ("guide", "Afficher ce guide de démarrage rapide"),
    ]

    for cmd, desc in commands:
        table.add_row(f"denoise {cmd}", desc)

    console.print(table)
    console.print()
    console.print("[dim]Lancez '[bold]denoise --help[/bold]' pour plus d'infos sur une commande.[/dim]")
    console.print()


@cli.command()
@click.option("--skip-generer", is_flag=True, help="Ignorer génération signaux test")
@click.option("--skip-bruit", is_flag=True, help="Ignorer ajout bruit")
@click.option("--skip-denoiser", is_flag=True, help="Ignorer débruitage")
@click.option("--skip-eval", is_flag=True, help="Ignorer évaluation")
@click.option("--methode", type=click.Choice(["fixe", "adaptatif", "les-deux"]), default="les-deux", help="Méthode débruitage")
def pipeline(skip_generer, skip_bruit, skip_denoiser, skip_eval, methode):
    """🚀 Lancer le pipeline complet de débruitage."""
    print_header("Pipeline Complet", "Propre → Bruit → Débruitage → Évaluation")

    if not check_scilab():
        print_error("Scilab introuvable ! Installez : sudo apt install scilab")
        return

    etapes = []
    if not skip_generer: etapes.append(("generate_test_signal.sce", "Générer signaux test"))
    if not skip_bruit: etapes.append(("emit_noisy.sce", "Ajouter bruit à 5 niveaux SNR"))
    if not skip_denoiser:
        if methode in ["fixe", "les-deux"]:
            etapes.append(("denoise.sce", "Débruiter (α fixe=3)"))
        if methode in ["adaptatif", "les-deux"]:
            etapes.append(("denoise_adaptive.sce", "Débruiter (α adaptatif)"))
    if not skip_eval: etapes.append(("evaluate.sce", "Évaluer résultats"))

    if not etapes:
        print_warning("Toutes les étapes ignorées !")
        return

    # Fichiers de sortie attendus par étape + timeouts
    # Scripts batch (denoise*.sce) : pas de surveillance fichier (créent 1er fichier tôt mais continuent)
    # Autres : surveillance fichier pour retour rapide
    output_files_map = {
        "generate_test_signal.sce": (CLEAN_DIR / "test_speech_chirp.wav", 60, True),
        "emit_noisy.sce": (NOISY_DIR / "test_speech_chirp_snr0.wav", 60, True),
        "denoise.sce": (None, 180, False),           # batch : timeout seul (20 fichiers ≈ 2 min)
        "denoise_adaptive.sce": (None, 300, False),  # batch : timeout seul (20 fichiers ≈ 3-4 min)
        "evaluate.sce": (RESULTS_DIR / "report.md", 180, True),
    }

    with Progress(
        SpinnerColumn(),
        TextColumn("[progress.description]{task.description}"),
        BarColumn(),
        TimeElapsedColumn(),
        console=console,
    ) as progress:
        for i, (script, desc) in enumerate(etapes, 1):
            task = progress.add_task(f"[cyan]{desc}[/cyan]", total=1)

            expected_out, timeout, watch_file = output_files_map.get(script, (None, 60, True))
            result = run_scilab(script, output_file=str(expected_out) if (expected_out and watch_file) else None, timeout=timeout)
            if result.returncode != 0:
                progress.update(task, completed=1)
                print_error(f"Échec : {desc} (code retour: {result.returncode})")
                return

            progress.update(task, completed=1)
            print_success(f"{desc} — Terminé")

    print_success("Pipeline terminé ! 🎉")
    console.print()
    print_info("Résultats disponibles dans :")
    console.print(f"  [cyan]📁 {RESULTS_DIR}/[/cyan]")
    console.print(f"  [cyan]📁 {DENOISED_DIR}/[/cyan]")
    console.print()
    console.print("[dim]Voir rapport : [bold]cat scilab/results/report.md[/bold][/dim]")


@cli.command()
@click.argument("fichier_entree", type=click.Path(exists=True))
@click.option("-o", "--sortie", type=click.Path(), help="Chemin fichier sortie")
@click.option("-m", "--methode", type=click.Choice(["fixe", "adaptatif", "wiener"]), default="adaptatif", help="Méthode débruitage")
@click.option("--alpha", type=float, default=3.0, help="Alpha fixe (facteur sur-soustraction)")
@click.option("--beta", type=float, default=0.02, help="Facteur plancher spectral")
@click.option("--duree-bruit", type=float, default=0.5, help="Durée préfixe bruit seul (secondes)")
def denoiser(fichier_entree, sortie, methode, alpha, beta, duree_bruit):
    """🎧 Débruiter un fichier audio unique (WAV, MP3, FLAC, OGG, M4A, etc.)."""
    print_header("Débruiter Fichier", f"Méthode : {methode} • α={alpha} • β={beta}")

    if not check_scilab():
        print_error("Scilab introuvable ! Installez : sudo apt install scilab")
        return

    if not check_ffmpeg():
        print_warning("ffmpeg non trouvé — seuls les fichiers WAV seront supportés")
        print_info("Installez ffmpeg : sudo apt install ffmpeg")

    chemin_entree = Path(fichier_entree).resolve()

    if sortie:
        chemin_sortie = Path(sortie).resolve()
    else:
        stem = chemin_entree.stem
        chemin_sortie = chemin_entree.parent / f"{stem}_denoised_{methode}.wav"

    # Convertir en WAV si nécessaire (via Python ffmpeg - plus fiable que unix_g de Scilab)
    wav_path = chemin_entree
    temp_wav = None
    if chemin_entree.suffix.lower() != '.wav':
        if check_ffmpeg():
            import tempfile
            with tempfile.NamedTemporaryFile(suffix='.wav', delete=False) as tmp:
                temp_wav = tmp.name
            print_info(f"Conversion {chemin_entree.suffix.upper()} → WAV via ffmpeg...")
            result = subprocess.run(
                ["ffmpeg", "-y", "-i", str(chemin_entree), "-ac", "1", "-c:a", "pcm_s16le", temp_wav],
                capture_output=True, text=True
            )
            if result.returncode != 0:
                print_error(f"Conversion ffmpeg échouée : {result.stderr}")
                return
            wav_path = Path(temp_wav)
            print_success(f"Converti : {wav_path}")
        else:
            print_error("Fichier non-WAV détecté mais ffmpeg absent. Installez ffmpeg ou convertissez manuellement.")
            return

    # Nom de base pour le fichier bruité (sans extension)
    fichier_bruite = wav_path.name
    base_name = wav_path.stem
    import re
    base_name = re.sub(r'_denoised_(fixe|adaptatif|fixed|adaptive|wiener)$', '', base_name)

    # Copier le WAV vers data/noisy/ pour traitement (si pas déjà là)
    NOISY_DIR.mkdir(parents=True, exist_ok=True)
    noisy_dest = NOISY_DIR / fichier_bruite
    if wav_path.resolve() != noisy_dest.resolve():
        shutil.copy2(wav_path, noisy_dest)
        print_info(f"Copié vers {noisy_dest}")
    else:
        print_info(f"Fichier déjà dans {NOISY_DIR}")

    # Nettoyer fichier WAV temporaire si créé
    if temp_wav and Path(temp_wav).exists():
        Path(temp_wav).unlink()

    # Créer script Scilab temporaire pour fichier unique
    script_content = f"""
// Débruitage fichier unique
exec('lib_audio.sci', -1);
exec('lib_stft.sci', -1);

noisy_dir = '{NOISY_DIR}/';
denoised_dir = '{DENOISED_DIR}/';

if ~isdir(denoised_dir) then mkdir(denoised_dir); end

noisy_path = noisy_dir + '{fichier_bruite}';
[_, file_name, _] = fileparts(noisy_path);

// Nettoyer nom : retirer _denoised_ existant
file_name = strsubst(file_name, '_denoised_fixe', '');
file_name = strsubst(file_name, '_denoised_adaptatif', '');
file_name = strsubst(file_name, '_denoised_fixed', '');
file_name = strsubst(file_name, '_denoised_adaptive', '');
file_name = strsubst(file_name, '_denoised_wiener', '');

disp('Traitement : ' + file_name);
[noisy_signal, fs] = load_audio(noisy_path);
fs_global = fs;

N_signal = length(noisy_signal);

N = 1024;
hop = 512;
window = hann_window(N);

noise_duration = {duree_bruit};
N_noise_prefix = round(noise_duration * fs);
noise_frames = floor(N_noise_prefix / hop);

X = stft(noisy_signal, N, hop, window);
Pn = estimate_noise_profile(X, noise_frames);
"""

    if methode == "fixe":
        script_content += f"""
alpha = {alpha};
beta = {beta};
[X_denoised, G] = spectral_subtraction(X, Pn, alpha, beta);
method_str = 'fixe';
"""
    elif methode == "adaptatif":
        script_content += f"""
alpha_min = 1.0;
alpha_max = 4.0;
beta = {beta};
[X_denoised, G, alpha_frame] = adaptive_spectral_subtraction(X, Pn, alpha_min, alpha_max, beta);
method_str = 'adaptatif';
disp('Alpha adaptatif range : ' + string(round(min(alpha_frame)*100)/100) + ' - ' + string(round(max(alpha_frame)*100)/100));
"""
    else:  # wiener
        script_content += f"""
[X_denoised, G] = wiener_filter(X, Pn);
method_str = 'wiener';
"""

    # Précalculer le nom de fichier de sortie attendu pour surveillance
    expected_output = DENOISED_DIR / f"{base_name}_denoised_{methode}.wav"

    script_content += f"""
denoised_signal = istft(X_denoised, N, hop, window, N_signal);
if length(denoised_signal) > N_signal then
    denoised_signal = denoised_signal(1:N_signal);
end

output_name = file_name + '_denoised_' + method_str + '.wav';
save_audio(denoised_dir + output_name, denoised_signal, fs);
disp('Sauvé : ' + denoised_dir + output_name);
"""

    # Écrire et exécuter script temp
    import tempfile
    with tempfile.NamedTemporaryFile(mode='w', suffix='.sce', delete=False, dir=SCILAB_DIR) as f:
        f.write(script_content)
        temp_script = f.name

    try:
        with Progress(
            SpinnerColumn(),
            TextColumn("[progress.description]{task.description}"),
            console=console,
            transient=True,  # Spinner disparaît à la fin
        ) as progress:
            task = progress.add_task(f"[cyan]Débruitage {fichier_bruite}...[/cyan]", total=1)

            # Surveiller le fichier de sortie au lieu d'attendre JVM shutdown
            result = run_scilab(Path(temp_script).name, output_file=str(expected_output), timeout=60)

            if result.returncode != 0:
                progress.update(task, completed=1)
                print_error(f"Débruitage échoué ! ({result.stderr})")
                return

            progress.update(task, completed=1)

        print_success("Débruitage terminé !")

        # Trouver fichier sortie
        output_files = list(DENOISED_DIR.glob(f"*{base_name}*denoised_{methode}*.wav"))
        if output_files:
            out_file = output_files[0]
            if chemin_sortie != out_file:
                shutil.copy2(out_file, chemin_sortie)
                print_info(f"Copié vers : {chemin_sortie}")
            else:
                print_info(f"Sortie : {out_file}")

            # Info fichier
            size = out_file.stat().st_size / 1024
            console.print(f"[dim]Taille : {size:.1f} KB[/dim]")
    finally:
        Path(temp_script).unlink(missing_ok=True)


@cli.command()
@click.option("--host", default="0.0.0.0", help="Hôte à écouter")
@click.option("--port", default=5000, help="Port à écouter")
@click.option("--debug", is_flag=True, help="Mode debug")
def api(host, port, debug):
    """🌐 Démarrer le serveur Flask API pour transport fichiers."""
    print_header("Serveur Flask API", f"http://{host}:{port}")

    if not (API_DIR / "venv").exists():
        print_warning("Environnement virtuel introuvable. Création...")
        run_python("-m", "venv", "venv")
        run_python("-m", "pip", "install", "-r", "requirements.txt")

    print_info("Démarrage serveur... Ctrl+C pour arrêter")
    console.print()

    env = os.environ.copy()
    venv_bin = API_DIR / "venv" / "bin"
    env["PATH"] = f"{venv_bin}:{env['PATH']}"

    try:
        subprocess.run(
            [str(venv_bin / "python"), "app.py", "--host", host, "--port", str(port)] + (["--debug"] if debug else []),
            cwd=API_DIR,
            env=env
        )
    except KeyboardInterrupt:
        print_warning("Serveur arrêté")


@cli.command()
def generer():
    """🎼 Générer signaux test synthétiques."""
    print_header("Générer Signaux Test", "4 signaux • 16 kHz • 3 secondes")

    if not check_scilab():
        print_error("Scilab introuvable !")
        return

    with Progress(SpinnerColumn(), TextColumn("[progress.description]{task.description}"), console=console, transient=True) as progress:
        task = progress.add_task("[cyan]Génération signaux...[/cyan]", total=1)
        result = run_scilab("generate_test_signal.sce", output_file=str(CLEAN_DIR / "test_speech_chirp.wav"), timeout=60)
        progress.update(task, completed=1)

    if result.returncode == 0:
        print_success("Signaux générés !")
        fichiers = list(CLEAN_DIR.glob("*.wav"))
        for f in fichiers:
            print_info(f"  📄 {f.name}")
    else:
        print_error(f"Génération échouée ! (code retour: {result.returncode})")


@cli.command()
def ajouter_bruit():
    """🔊 Ajouter bruit aux fichiers propres à plusieurs niveaux SNR."""
    print_header("Ajouter Bruit", "5 niveaux SNR (0,5,10,15,20 dB) + préfixe 0.5s bruit seul")

    if not check_scilab():
        print_error("Scilab introuvable !")
        return

    fichiers_propres = list(CLEAN_DIR.glob("*.wav"))
    if not fichiers_propres:
        print_warning("Aucun fichier propre trouvé ! Lancez 'denoise generer' d'abord.")
        return

    print_info(f"Trouvé {len(fichiers_propres)} fichier(s) propre(s)")

    with Progress(SpinnerColumn(), TextColumn("[progress.description]{task.description}"), console=console, transient=True) as progress:
        task = progress.add_task("[cyan]Ajout bruit...[/cyan]", total=1)
        result = run_scilab("emit_noisy.sce", output_file=str(NOISY_DIR / "test_speech_chirp_snr0.wav"), timeout=60)
        progress.update(task, completed=1)

    if result.returncode == 0:
        print_success("Fichiers bruités créés !")
        fichiers = list(NOISY_DIR.glob("*_snr*.wav"))
        print_info(f"Généré {len(fichiers)} fichiers bruités dans {NOISY_DIR}")
    else:
        print_error(f"Échec ! (code retour: {result.returncode})")


@cli.command()
@click.option("--methode", type=click.Choice(["fixe", "adaptatif", "les-deux"]), default="les-deux", help="Méthode débruitage à lancer")
def denoiser_lot(methode):
    """🎧 Débruiter tous les fichiers bruités par lot."""
    print_header("Débruitage par Lot", f"Méthode : {methode}")

    if not check_scilab():
        print_error("Scilab introuvable !")
        return

    fichiers_bruites = list(NOISY_DIR.glob("*_snr*.wav"))
    fichiers_bruites = [f for f in fichiers_bruites if "_noise_" not in f.name]

    if not fichiers_bruites:
        print_warning("Aucun fichier bruité trouvé ! Lancez 'denoise ajouter-bruit' d'abord.")
        return

    print_info(f"Trouvé {len(fichiers_bruites)} fichier(s) bruité(s)")

    scripts = []
    # Batch scripts : pas de surveillance fichier (créent 1er fichier tôt mais continuent)
    scripts = []
    if methode in ["fixe", "les-deux"]:
        scripts.append(("denoise.sce", "α fixe=3", None, 120))
    if methode in ["adaptatif", "les-deux"]:
        scripts.append(("denoise_adaptive.sce", "α adaptatif", None, 300))

    for script, desc, expected_out, timeout in scripts:
        with Progress(SpinnerColumn(), TextColumn("[progress.description]{task.description}"), console=console, transient=True) as progress:
            task = progress.add_task(f"[cyan]{desc}...[/cyan]", total=1)
            result = run_scilab(script, output_file=str(expected_out) if expected_out else None, timeout=timeout)
            progress.update(task, completed=1)

        if result.returncode == 0:
            print_success(f"{desc} terminé !")
        else:
            print_error(f"{desc} échoué ! (code retour: {result.returncode})")


@cli.command()
def evaluer():
    """📊 Évaluer résultats débruitage (SNR, spectrogrammes, rapport)."""
    print_header("Évaluer Résultats", "Métriques SNR + spectrogrammes + rapport Markdown")

    if not check_scilab():
        print_error("Scilab introuvable !")
        return

    fichiers_denoises = list(DENOISED_DIR.glob("*_denoised_*.wav"))
    if not fichiers_denoises:
        print_warning("Aucun fichier débruité trouvé ! Lancez le débruitage d'abord.")
        return

    with Progress(SpinnerColumn(), TextColumn("[progress.description]{task.description}"), console=console, transient=True) as progress:
        task = progress.add_task("[cyan]Évaluation...[/cyan]", total=1)
        result = run_scilab("evaluate.sce", output_file=str(RESULTS_DIR / "report.md"), timeout=120)
        progress.update(task, completed=1)

    if result.returncode == 0:
        print_success("Évaluation terminée !")

        # Afficher résumé
        rapport = RESULTS_DIR / "report.md"
        if rapport.exists():
            console.print()
            console.print(Panel.fit(
                f"[bold]Rapport :[/bold] {rapport}\n"
                f"[bold]Tableau SNR :[/bold] {RESULTS_DIR}/snr_table.csv\n"
                f"[bold]Spectrogrammes :[/bold] {RESULTS_DIR}/spectrograms/",
                title="📁 Fichiers de sortie",
                border_style="green"
            ))
    else:
        print_error(f"Évaluation échouée ! (code retour: {result.returncode})")


@cli.command()
def statut():
    """📋 Afficher statut projet et arborescence."""
    print_header("Statut Projet")

    # Vérifications système
    table = Table(show_header=True, header_style="bold cyan", box=None)
    table.add_column("Composant", style="bold")
    table.add_column("Statut", justify="center")
    table.add_column("Détails", style="dim")

    scilab_ok = check_scilab()
    ffmpeg_ok = check_ffmpeg()
    venv_ok = (API_DIR / "venv").exists()

    table.add_row("Scilab", "✓" if scilab_ok else "✗", "scilab -version" if scilab_ok else "sudo apt install scilab")
    table.add_row("ffmpeg", "✓" if ffmpeg_ok else "✗", "support multi-format" if ffmpeg_ok else "sudo apt install ffmpeg")
    table.add_row("Python venv", "✓" if venv_ok else "✗", "dépendances API" if venv_ok else "lancez 'denoise api' une fois")

    console.print(table)
    console.print()

    # Arborescence
    console.print("[bold]📁 Structure Projet :[/bold]")
    show_file_tree(ROOT, max_depth=3)
    console.print()

    # Stats données
    stats_table = Table(show_header=True, header_style="bold cyan", box=None)
    stats_table.add_column("Dossier", style="bold")
    stats_table.add_column("Fichiers", justify="right")
    stats_table.add_column("Taille Totale", justify="right")

    for nom, chemin in [
        ("Propres", CLEAN_DIR),
        ("Bruités", NOISY_DIR),
        ("Débruités", DENOISED_DIR),
        ("Résultats", RESULTS_DIR),
    ]:
        if chemin.exists():
            fichiers = list(chemin.rglob("*"))
            fichiers = [f for f in fichiers if f.is_file()]
            taille_totale = sum(f.stat().st_size for f in fichiers)
            taille_str = f"{taille_totale/1024/1024:.1f} MB" if taille_totale > 1024*1024 else f"{taille_totale/1024:.1f} KB"
            stats_table.add_row(nom, str(len(fichiers)), taille_str)
        else:
            stats_table.add_row(nom, "0", "—")

    console.print(stats_table)


@cli.command()
@click.option("--force", "-f", is_flag=True, help="Ignorer confirmation")
def nettoyer(force):
    """🗑️ Supprimer tous les fichiers générés (garde le code source)."""
    if not force:
        if not Confirm.ask("[yellow]Cela supprimera toutes les données générées. Continuer ?[/yellow]"):
            return

    print_header("Nettoyer Projet", "Suppression fichiers générés...")

    dossiers_nettoyer = [CLEAN_DIR, NOISY_DIR, DENOISED_DIR, RESULTS_DIR, API_DIR / "uploads"]
    supprimes = 0

    for d in dossiers_nettoyer:
        if d.exists():
            for f in d.rglob("*"):
                if f.is_file():
                    f.unlink()
                    supprimes += 1
            # Supprimer sous-dossiers vides
            for sous_dossier in sorted(d.rglob("*"), key=lambda x: len(x.parts), reverse=True):
                if sous_dossier.is_dir() and not any(sous_dossier.iterdir()):
                    sous_dossier.rmdir()

    print_success(f"Supprimé {supprimes} fichiers")


@cli.command()
def docteur():
    """🏥 Vérifier dépendances système et santé projet."""
    print_header("Docteur Système", "Vérification dépendances et configuration")

    checks = []

    # Scilab
    if check_scilab():
        result = subprocess.run(["scilab", "-version"], capture_output=True, text=True)
        version = result.stdout.strip() or result.stderr.strip()
        checks.append(("Scilab", True, version))
    else:
        checks.append(("Scilab", False, "Non installé — sudo apt install scilab"))

    # ffmpeg
    if check_ffmpeg():
        result = subprocess.run(["ffmpeg", "-version"], capture_output=True, text=True)
        version = result.stdout.split("\n")[0]
        checks.append(("ffmpeg", True, version))
    else:
        checks.append(("ffmpeg", False, "Non installé — sudo apt install ffmpeg"))

    # Python venv
    venv_python = API_DIR / "venv" / "bin" / "python"
    if venv_python.exists():
        result = subprocess.run([str(venv_python), "-c", "import flask; print(flask.__version__)"], capture_output=True, text=True)
        checks.append(("Python venv", True, f"Flask {result.stdout.strip()}"))
    else:
        checks.append(("Python venv", False, "Non créé — lancez 'denoise api' une fois"))

    # Fichiers projet
    fichiers_requis = [
        "scilab/lib_audio.sci",
        "scilab/lib_stft.sci",
        "scilab/generate_test_signal.sce",
        "scilab/emit_noisy.sce",
        "scilab/denoise.sce",
        "scilab/denoise_adaptive.sce",
        "scilab/evaluate.sce",
        "scilab/run_pipeline.sce",
        "api/app.py",
        "api/requirements.txt",
    ]

    manquants = []
    for f in fichiers_requis:
        if not (ROOT / f).exists():
            manquants.append(f)

    if manquants:
        checks.append(("Fichiers source", False, f"Manquants : {', '.join(manquants)}"))
    else:
        checks.append(("Fichiers source", True, "Tous présents"))

    # Afficher résultats
    table = Table(show_header=True, header_style="bold cyan")
    table.add_column("Vérification", style="bold")
    table.add_column("Statut", justify="center", width=10)
    table.add_column("Détails")

    tout_ok = True
    for nom, ok, detail in checks:
        statut = "[green]✓ OK[/green]" if ok else "[red]✗ ÉCHEC[/red]"
        table.add_row(nom, statut, detail)
        if not ok:
            tout_ok = False

    console.print(table)
    console.print()

    if tout_ok:
        print_success("Tous les tests passés ! 🎉")
    else:
        print_warning("Certains tests échoués. Corrigez les problèmes ci-dessus.")


@cli.command()
def guide():
    """📖 Afficher le guide de démarrage rapide (Getting Started)."""
    console.print()
    console.print(Panel.fit(
        Align.center(
            "[bold cyan]📖 Guide de Démarrage Rapide[/bold cyan]\n"
            "[dim]Pipeline Débruitage Audio — Scilab + Flask[/dim]"
        ),
        border_style="cyan",
        padding=(1, 4)
    ))

    # ─── Prérequis ───
    console.print(Rule("[bold]1. Prérequis[/bold]", style="cyan"))
    console.print()

    prereq_table = Table(show_header=True, header_style="bold cyan", box=None)
    prereq_table.add_column("Outil", style="bold green", width=15)
    prereq_table.add_column("Commande d'installation", style="white")
    prereq_table.add_column("Vérification", style="dim")

    prereqs = [
        ("Scilab", "sudo apt install scilab", "scilab -version"),
        ("ffmpeg", "sudo apt install ffmpeg", "ffmpeg -version"),
        ("Python 3.8+", "sudo apt install python3 python3-venv", "python3 --version"),
    ]
    for outil, cmd, verif in prereqs:
        prereq_table.add_row(outil, cmd, verif)
    console.print(prereq_table)
    console.print()

    # ─── Installation ───
    console.print(Rule("[bold]2. Installation du Projet[/bold]", style="cyan"))
    console.print()
    console.print("[bold]Option A : Clone + setup auto (recommandé)[/bold]")
    console.print("  [dim]# Le CLI crée l'env virtuel et installe les deps automatiquement[/dim]")
    console.print("  [green]git clone <repo>[/green]")
    console.print("  [green]cd denoiser[/green]")
    console.print("  [green]./denoise docteur[/green]        [dim]# Vérifie tout[/dim]")
    console.print("  [green]./denoise pipeline[/green]         [dim]# Lance tout[/dim]")
    console.print()
    console.print("[bold]Option B : Installation manuelle[/bold]")
    console.print("  [green]cd api && python3 -m venv venv && ./venv/bin/pip install -r requirements.txt[/green]")
    console.print()

    # ─── Démarrage rapide ───
    console.print(Rule("[bold]3. Démarrage Rapide (3 commandes)[/bold]", style="cyan"))
    console.print()
    quick_table = Table(show_header=True, header_style="bold cyan", box=None)
    quick_table.add_column("Étape", style="bold yellow", width=8)
    quick_table.add_column("Commande", style="bold green", width=35)
    quick_table.add_column("Ce qui se passe", style="white")

    quick_table.add_row("1", "./denoise generer", "Crée 4 signaux test synthétiques (3s, 16kHz)")
    quick_table.add_row("2", "./denoise ajouter-bruit", "Ajoute bruit gaussien à 5 SNR (0→20dB) + 0.5s bruit seul")
    quick_table.add_row("3", "./denoise pipeline", "Lance tout : débruitage (fixe+adaptatif) + évaluation")
    console.print(quick_table)
    console.print()

    # ─── Utilisation avec VOS fichiers ───
    console.print(Rule("[bold]4. Utiliser VOS Fichiers Audio[/bold]", style="cyan"))
    console.print()
    console.print("[bold]Cas A : Vous avez des fichiers PROPRES (pipeline complet)[/bold]")
    console.print("  [green]cp vos_fichiers/*.{wav,mp3,flac,ogg,m4a} scilab/data/clean/[/green]")
    console.print("  [green]./denoise pipeline[/green]")
    console.print("  → Génère bruit + débruite + évalue automatiquement")
    console.print()
    console.print("[bold]Cas B : Vous avez des fichiers DÉJÀ BRUITÉS (débruitage direct)[/bold]")
    console.print("  [green]cp vos_fichiers_bruites/*.{wav,mp3,flac,ogg,m4a} scilab/data/noisy/[/green]")
    console.print("  [green]./denoise denoiser-lot --methode adaptatif[/green]   [dim](recommandé pour parole)[/dim]")
    console.print("  [green]./denoise denoiser-lot --methode fixe[/green]           [dim](α=3 constant)[/dim]")
    console.print("  → Résultats dans [cyan]scilab/data/denoised/[/cyan]")
    console.print()
    console.print("[bold]Cas C : Un seul fichier à débruiter[/bold]")
    console.print("  [green]./denoise denoiser mon_audio.mp3 --methode adaptatif[/green]")
    console.print("  [green]./denoise denoiser mon_audio.wav -o sortie_propre.wav[/green]")
    console.print()

    # ─── Formats supportés ───
    console.print(Rule("[bold]5. Formats Audio Supportés[/bold]", style="cyan"))
    console.print()
    fmt_table = Table(show_header=True, header_style="bold cyan", box=None)
    fmt_table.add_column("Natif", style="bold green")
    fmt_table.add_column("Via ffmpeg (auto)", style="white")
    fmt_table.add_row("WAV", "MP3, FLAC, OGG, M4A, AAC, WMA, AIFF, AIF")
    console.print(fmt_table)
    console.print("[dim]Note : ffmpeg convertit automatiquement en WAV mono 16-bit temporaire[/dim]")
    console.print()

    # ─── Résultats ───
    console.print(Rule("[bold]6. Résultats & Sorties[/bold]", style="cyan"))
    console.print()
    out_table = Table(show_header=True, header_style="bold cyan", box=None)
    out_table.add_column("Dossier", style="bold")
    out_table.add_column("Contenu", style="white")
    out_table.add_row("scilab/data/clean/", "Signaux propres originaux (référence)")
    out_table.add_row("scilab/data/noisy/", "Fichiers bruités + _clean_ref.wav (alignés)")
    out_table.add_row("scilab/data/denoised/", "Fichiers débruités *_denoised_fixe.wav + *_denoised_adaptatif.wav")
    out_table.add_row("scilab/results/", "snr_table.csv + report.md + spectrograms/ (CSV)")
    console.print(out_table)
    console.print()

    # ─── Commandes utiles ───
    console.print(Rule("[bold]7. Commandes Utiles au Quotidien[/bold]", style="cyan"))
    console.print()
    cmd_table = Table(show_header=True, header_style="bold cyan", box=None)
    cmd_table.add_column("Commande", style="bold green", width=30)
    cmd_table.add_column("Usage", style="white")

    cmd_table.add_row("./denoise statut", "Voir arborescence + nb fichiers + tailles")
    cmd_table.add_row("./denoise docteur", "Vérifier Scilab, ffmpeg, venv, fichiers source")
    cmd_table.add_row("./denoise evaluer", "Recalculer SNR + nouveau rapport + spectrogrammes")
    cmd_table.add_row("./denoise api", "Lancer serveur Flask (upload/download via curl)")
    cmd_table.add_row("./denoise nettoyer", "Supprimer toutes données générées (garde code)")
    cmd_table.add_row("./denoise pipeline --skip-generer", "Relancer sans régénérer signaux test")
    cmd_table.add_row("./denoise pipeline --methode fixe", "Pipeline rapide (α fixe seulement)")
    console.print(cmd_table)
    console.print()

    # ─── API Flask ───
    console.print(Rule("[bold]8. API Flask (Transport Fichiers)[/bold]", style="cyan"))
    console.print()
    console.print("[bold]Démarrer :[/bold] [green]./denoise api[/green]  → [cyan]http://localhost:5000[/cyan]")
    console.print()
    console.print("[bold]Endpoints :[/bold]")
    api_table = Table(show_header=True, header_style="bold cyan", box=None)
    api_table.add_column("Méthode", style="bold yellow", width=10)
    api_table.add_column("Endpoint", style="bold green", width=25)
    api_table.add_column("Description", style="white")
    api_table.add_row("GET", "/health", "Health check")
    api_table.add_row("POST", "/upload", "Upload WAV → retourne file_id")
    api_table.add_row("GET", "/download/<id>", "Télécharger fichier")
    api_table.add_row("GET", "/list", "Lister fichiers")
    api_table.add_row("DELETE", "/delete/<id>", "Supprimer fichier")
    console.print(api_table)
    console.print()
    console.print("[bold]Exemple curl :[/bold]")
    console.print("  [green]curl -F \"file=@scilab/data/noisy/test_chirp_snr5.wav\" http://localhost:5000/upload[/green]")
    console.print("  [dim]→ {\"file_id\":\"...\",\"download_url\":\"/download/...\"}[/dim]")
    console.print("  [green]curl http://localhost:5000/download/<file_id> -o sortie.wav[/green]")
    console.print()

    # ─── Architecture ───
    console.print(Rule("[bold]9. Architecture (Mémo)[/bold]", style="cyan"))
    console.print()
    console.print("""
    ┌─────────────┐    ┌─────────────┐    ┌─────────────┐    ┌─────────────┐    ┌─────────────┐
    │  Propres    │───▶│  + Bruit    │───▶│  Flask API  │───▶│  Scilab     │───▶│  Débruités  │
    │  data/clean/│    │  data/noisy/│    │  :5000      │    │  STFT/SS    │    │  data/deno/ │
    └─────────────┘    └─────────────┘    └─────────────┘    └─────────────┘    └─────────────┘
         4 fichiers        20 fichiers         Transport         2 méthodes          40 sorties
      (3s, 16kHz)       (5 SNR × 4 sig)      (optionnel)       (fixe + adaptatif)   + métriques
    """)
    console.print()

    # ─── Paramètres clés ───
    console.print(Rule("[bold]10. Paramètres Clés (Pour Aller Plus Loin)[/bold]", style="cyan"))
    console.print()
    param_table = Table(show_header=True, header_style="bold cyan", box=None)
    param_table.add_column("Paramètre", style="bold")
    param_table.add_column("Valeur", style="green")
    param_table.add_column("Description", style="white")

    params = [
        ("fs", "16000 Hz", "Fréquence échantillonnage"),
        ("N (FFT)", "1024", "~64 ms, résolution ~15.6 Hz"),
        ("hop", "512", "50% recouvrement (COLA)"),
        ("Fenêtre", "Hann", "COLA-compliant pour OLA parfait"),
        ("α fixe", "3.0", "Sur-soustraction (2-4)"),
        ("α adaptatif", "1→4", "Berouti 1979 selon SNR trame"),
        ("β (beta)", "0.02", "Plancher spectral anti-bruit musical"),
        ("Préfixe bruit", "0.5 s", "Segment bruit-seul pour profilage"),
    ]
    for p, v, d in params:
        param_table.add_row(p, v, d)
    console.print(param_table)
    console.print()

    # ─── Aide ───
    console.print(Rule("[bold]Besoin d'aide ?[/bold]", style="cyan"))
    console.print()
    console.print("  [green]./denoise --help[/green]           → Aide générale")
    console.print("  [green]./denoise <commande> --help[/green] → Aide sur une commande")
    console.print("  [green]cat README.md[/green]              → Documentation complète")
    console.print("  [green]cat AUDIT.md[/green]               → Audit technique complet")
    console.print("  [green]cat scilab/results/report.md[/green] → Dernier rapport d'évaluation")
    console.print()
    console.print(Panel.fit(
        "[bold green]🎉 Prêt à débruiter ![/bold green]\n\n"
        "Lancez : [bold cyan]./denoise pipeline[/bold cyan] pour le test complet\n"
        "Ou : [bold cyan]./denoise denoiser mon_fichier.mp3[/bold cyan] pour votre audio",
        border_style="green",
        padding=(1, 2)
    ))


# ─── Point d'entrée ──────────────────────────────────────────────────────────────

if __name__ == "__main__":
    cli()