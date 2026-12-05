// =============================================================================
// denoise_adaptive.sce — Adaptive Spectral Subtraction Denoising
// =============================================================================
// Same as denoise.sce but with adaptive alpha per frame
// =============================================================================

exec('lib_audio.sci', -1);
exec('lib_stft.sci', -1);

noisy_dir = 'data/noisy/';
denoised_dir = 'data/denoised/';

N = 1024;
hop = 512;
window = hann_window(N);

// Adaptive parameters
alpha_min = 1.0;
alpha_max = 4.0;
beta = 0.02;
noise_duration = 0.5;

if ~isdir(denoised_dir) then mkdir(denoised_dir); end

noisy_files = listfiles(noisy_dir + '*_snr*.wav');
if isempty(noisy_files) then noisy_files = listfiles(noisy_dir + '*_snr*.WAV'); end

// Filter out _noise_ and _denoised_ files (avoid reprocessing outputs)
keep = [];
for i = 1:size(noisy_files, 1)
    fname = noisy_files(i, 1);
    if strindex(fname, '_noise_') == [] && strindex(fname, '_denoised_') == [] then
        keep = [keep; i];
    end
end
if ~isempty(keep)
    noisy_files = noisy_files(keep, :);
end

for f_idx = 1:size(noisy_files, 1)
    noisy_path = noisy_files(f_idx, 1);
    [_, file_name, _] = fileparts(noisy_path);

    disp('Processing (adaptive): ' + file_name);
    [noisy_signal, fs] = load_audio(noisy_path);
    fs_global = fs;

    N_signal = length(noisy_signal);
    N_noise_prefix = round(noise_duration * fs);
    noise_frames = floor(N_noise_prefix / hop);

    X = stft(noisy_signal, N, hop, window);
    Pn = estimate_noise_profile(X, noise_frames);

    [X_denoised, G, alpha_frame] = adaptive_spectral_subtraction(X, Pn, alpha_min, alpha_max, beta);

    denoised_signal = istft(X_denoised, N, hop, window, N_signal);
    if length(denoised_signal) > N_signal then
        denoised_signal = denoised_signal(1:N_signal);
    end

    output_name = file_name + '_denoised_adaptive.wav';
    save_audio(denoised_dir + output_name, denoised_signal, fs);
    disp('  Saved: ' + output_name + ' (alpha range: ' + string(round(min(alpha_frame)*100)/100) + '-' + string(round(max(alpha_frame)*100)/100) + ')');
end

disp('Adaptive denoising complete.');