// =============================================================================
// denoise.sce — Spectral Subtraction Denoising with STFT/Overlap-Add
// =============================================================================
// Loads noisy files from data/noisy/, applies spectral subtraction,
// saves denoised output to data/denoised/
// =============================================================================

// Load libraries
exec('lib_audio.sci', -1);
exec('lib_stft.sci', -1);

// -----------------------------------------------------------------------------
// Configuration
// -----------------------------------------------------------------------------
noisy_dir = 'data/noisy/';
denoised_dir = 'data/denoised/';

// STFT parameters
N = 1024;           // FFT size
hop = 512;          // 50% overlap
window = hann_window(N);

// Spectral subtraction parameters
alpha = 3.0;        // Oversubtraction factor (2-4)
beta = 0.02;        // Spectral floor (prevents musical noise)
noise_duration = 0.5;  // seconds of noise-only prefix

// Method: 'fixed' | 'adaptive' | 'wiener'
method = 'fixed';  // Change to 'adaptive' for SNR-adaptive alpha

// Create output directory
if ~isdir(denoised_dir) then
    mkdir(denoised_dir);
end

// -----------------------------------------------------------------------------
// Find noisy files (exclude _noise_ files which are noise-only references)
// -----------------------------------------------------------------------------
noisy_files = listfiles(noisy_dir + '*_snr*.wav');
if isempty(noisy_files) then
    noisy_files = listfiles(noisy_dir + '*_snr*.WAV');
end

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

if isempty(noisy_files) then
    error('No noisy files found in ' + noisy_dir + '. Run emit_noisy.sce first.');
end

disp('Found noisy files:');
for i = 1:size(noisy_files, 1)
    disp('  ' + noisy_files(i, 1));
end

// -----------------------------------------------------------------------------
// Process each noisy file
// -----------------------------------------------------------------------------
for f_idx = 1:size(noisy_files, 1)
    noisy_path = noisy_files(f_idx, 1);
    [_, file_name, _] = fileparts(noisy_path);

    disp('');
    disp('Processing: ' + file_name);

    // Load noisy signal
    [noisy_signal, fs] = load_audio(noisy_path);
    fs_global = fs;

    N_signal = length(noisy_signal);
    disp('  Signal length: ' + string(N_signal) + ' samples (' + string(N_signal/fs) + ' s)');

    // Calculate number of noise-only frames
    N_noise_prefix = round(noise_duration * fs);
    noise_frames = floor(N_noise_prefix / hop);
    disp('  Noise prefix: ' + string(N_noise_prefix) + ' samples = ' + string(noise_frames) + ' frames');

    if noise_frames < 2 then
        disp('  WARNING: Noise prefix too short for reliable estimation!');
    end

    // -------------------------------------------------------------------------
    // STFT Analysis
    // -------------------------------------------------------------------------
    disp('  Computing STFT...');
    X = stft(noisy_signal, N, hop, window);
    F = size(X, 1);
    T = size(X, 2);
    disp('  STFT shape: ' + string(F) + ' freq x ' + string(T) + ' frames');

    // -------------------------------------------------------------------------
    // Noise Profile Estimation (from noise-only prefix)
    // -------------------------------------------------------------------------
    disp('  Estimating noise profile from first ' + string(noise_frames) + ' frames...');
    Pn = estimate_noise_profile(X, noise_frames);

    // -------------------------------------------------------------------------
    // Denoising
    // -------------------------------------------------------------------------
    disp('  Applying denoising (method: ' + method + ')...');

    if method == 'fixed' then
        [X_denoised, G] = spectral_subtraction(X, Pn, alpha, beta);
    elseif method == 'adaptive' then
        [X_denoised, G, alpha_frame] = adaptive_spectral_subtraction(X, Pn, 1.0, 4.0, beta);
        disp('  Adaptive alpha range: ' + string(round(min(alpha_frame)*100)/100) + ' - ' + string(round(max(alpha_frame)*100)/100));
    elseif method == 'wiener' then
        [X_denoised, G] = wiener_filter(X, Pn);
    else
        error('Unknown method: ' + method);
    end

    // Gain statistics
    disp('  Gain stats: min=' + string(round(min(G)*1000)/1000) + ...
         ', max=' + string(round(max(G)*1000)/1000) + ...
         ', mean=' + string(round(mean(G)*1000)/1000));

    // -------------------------------------------------------------------------
    // ISTFT Reconstruction
    // -------------------------------------------------------------------------
    disp('  Reconstructing signal (ISTFT)...');
    denoised_signal = istft(X_denoised, N, hop, window, N_signal);

    // Ensure same length as input
    if length(denoised_signal) > N_signal then
        denoised_signal = denoised_signal(1:N_signal);
    elseif length(denoised_signal) < N_signal then
        denoised_signal = [denoised_signal; zeros(N_signal - length(denoised_signal), 1)];
    end

    // -------------------------------------------------------------------------
    // Save output
    // -------------------------------------------------------------------------
    output_name = file_name + '_denoised_' + method + '.wav';
    save_audio(denoised_dir + output_name, denoised_signal, fs);
    disp('  Saved: ' + denoised_dir + output_name);

    // Also save gain matrix for analysis (optional)
    // save(denoised_dir + file_name + '_gain.dat', 'G');
end

disp('');
disp('=== Denoising complete ===');
disp('Denoised files saved to: ' + denoised_dir);