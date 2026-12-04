// =============================================================================
// emit_noisy.sce — Generate noisy audio files at multiple SNR levels
// =============================================================================
// Loads clean audio from data/clean/, adds white Gaussian noise with 0.5s
// noise-only prefix, saves to data/noisy/ at SNRs: 0, 5, 10, 15, 20 dB
// =============================================================================

// Load libraries
exec('lib_audio.sci', -1);
exec('lib_stft.sci', -1);

// -----------------------------------------------------------------------------
// Configuration
// -----------------------------------------------------------------------------
clean_dir = 'data/clean/';
noisy_dir = 'data/noisy/';
target_snrs = [0, 5, 10, 15, 20];  // dB
noise_duration = 0.5;  // seconds of noise-only prefix

// Create output directory if needed
if ~isdir(noisy_dir) then
    mkdir(noisy_dir);
end

// -----------------------------------------------------------------------------
// Find clean audio files
// -----------------------------------------------------------------------------
clean_files = listfiles(clean_dir + '*.wav');
if isempty(clean_files) then
    clean_files = listfiles(clean_dir + '*.WAV');
end

if isempty(clean_files) then
    error('No WAV files found in ' + clean_dir + '. Please add clean audio files first.');
end

disp('Found clean files:');
for i = 1:size(clean_files, 1)
    disp('  ' + clean_files(i, 1));
end

// -----------------------------------------------------------------------------
// Process each clean file at each SNR
// -----------------------------------------------------------------------------
for f_idx = 1:size(clean_files, 1)
    clean_path = clean_files(f_idx, 1);
    [_, clean_name, _] = fileparts(clean_path);

    disp('');
    disp('Processing: ' + clean_name);

    // Load clean audio
    [clean_signal, fs] = load_audio(clean_path);

    // Store fs globally for add_noise
    fs_global = fs;

    // Normalize clean signal
    clean_signal = normalize_signal(clean_signal);

    // Save a copy of clean reference (aligned, without noise prefix)
    save_audio(noisy_dir + clean_name + '_clean_ref.wav', clean_signal, fs);

    for snr_db = target_snrs
        disp('  Generating SNR = ' + string(snr_db) + ' dB...');

        // Add noise
        [noisy_signal, noise_segment] = add_noise(clean_signal, snr_db, noise_duration);

        // Verify actual SNR (on the aligned portion, excluding noise prefix)
        N_prefix = length(noise_segment);
        aligned_noisy = noisy_signal(N_prefix+1:$);
        actual_snr = compute_snr(clean_signal, aligned_noisy);

        disp('    Target SNR: ' + string(snr_db) + ' dB, Actual SNR: ' + string(round(actual_snr*10)/10) + ' dB');

        // Save noisy file
        noisy_filename = clean_name + '_snr' + string(snr_db) + '.wav';
        save_audio(noisy_dir + noisy_filename, noisy_signal, fs);

        // Also save noise-only segment for verification
        noise_filename = clean_name + '_noise_snr' + string(snr_db) + '.wav';
        save_audio(noisy_dir + noise_filename, noise_segment, fs);
    end
end

disp('');
disp('=== Generation complete ===');
disp('Noisy files saved to: ' + noisy_dir);

// -----------------------------------------------------------------------------
// Optional: Quick verification with spectrograms
// -----------------------------------------------------------------------------
// Uncomment to generate quick spectrogram previews
/*
for f_idx = 1:length(clean_files)
    clean_path = clean_files(f_idx);
    [_, clean_name, _] = fileparts(clean_path);

    for snr_db = target_snrs
        noisy_path = noisy_dir + clean_name + '_snr' + string(snr_db) + '.wav';
        [noisy, fs] = load_audio(noisy_path);

        // Spectrogram of noisy
        X = stft(noisy, 1024, 512);
        S_db = spectrogram_db(X);

        // Plot
        scf();
        f = (0:size(S_db,1)-1)' * fs / 1024;
        t = (0:size(S_db,2)-1) * 512 / fs;
        Matplot(S_db);
        xtitle('Noisy: ' + clean_name + ' @ ' + string(snr_db) + ' dB', 'Time (frames)', 'Frequency (Hz)');
    end
end
*/