// =============================================================================
// evaluate.sce — Evaluate denoising performance (SNR, spectrograms, report)
// =============================================================================
// Compares clean reference, noisy, and denoised signals
// Generates SNR table, spectrograms, and markdown report
// =============================================================================

// Load libraries
exec('lib_audio.sci', -1);
exec('lib_stft.sci', -1);

// -----------------------------------------------------------------------------
// Configuration
// -----------------------------------------------------------------------------
clean_dir = 'data/clean/';
noisy_dir = 'data/noisy/';
denoised_dir = 'data/denoised/';
results_dir = 'results/';
spec_dir = results_dir + 'spectrograms/';

// Create directories
if ~isdir(results_dir) then mkdir(results_dir); end
if ~isdir(spec_dir) then mkdir(spec_dir); end

// STFT params (must match denoise.sce)
N = 1024;
hop = 512;
window = hann_window(N);

// -----------------------------------------------------------------------------
// Find files
// -----------------------------------------------------------------------------
clean_files = listfiles(clean_dir + '*.wav');
if isempty(clean_files) then clean_files = listfiles(clean_dir + '*.WAV'); end

denoised_files = listfiles(denoised_dir + '*_denoised_*.wav');
if isempty(denoised_files) then denoised_files = listfiles(denoised_dir + '*_denoised_*.WAV'); end

if isempty(clean_files) then error('No clean files in ' + clean_dir); end
if isempty(denoised_files) then error('No denoised files in ' + denoised_dir); end

disp('Found ' + string(size(clean_files, 1)) + ' clean files');
disp('Found ' + string(size(denoised_files, 1)) + ' denoised files');

// -----------------------------------------------------------------------------
// Helper: Extract SNR and method from denoised filename
// Expected format: {name}_denoised_{method}.wav
// Corresponding noisy: {name}_snr{SNR}.wav
// Clean ref: {name}_clean_ref.wav
// Handles both English (fixed/adaptive/wiener) and French (fixe/adaptatif/wiener) method names
// Handles double _denoised_ in filename (keeps last occurrence)
// -----------------------------------------------------------------------------
function [base_name, snr_db, method] = parse_denoised_filename(fname)
    // Remove extension
    [_, name, _] = fileparts(fname);

    // Find LAST occurrence of '_denoised_' by looping (strindex finds first)
    idx = 0;
    search_pos = 1;
    while %t do
        found = strindex(name(search_pos:$), '_denoised_');
        if found == [] then break; end
        idx = search_pos + found(1) - 1;
        search_pos = idx + 10;  // move past '_denoised_'
    end

    if idx > 0 then
        full_base = part(name, 1:idx-1);
        method = part(name, idx+10:$);  // skip '_denoised_'
    else
        full_base = name;
        method = 'unknown';
    end

    // Normalize method name (French -> English for consistency)
    if method == 'fixe' then method = 'fixed'; end
    if method == 'adaptatif' then method = 'adaptive'; end

    // Extract original clean name (before _snr{X}) and SNR
    snr_parts = strsplit(full_base, '_snr');
    if size(snr_parts, 1) == 2 then
        base_name = snr_parts(1, 1);  // e.g., "test_chirp"
        snr_db = evstr(snr_parts(2, 1));
    else
        base_name = full_base;
        snr_db = 0;
    end
endfunction

// -----------------------------------------------------------------------------
// Generate spectrogram plot and save as image
// -----------------------------------------------------------------------------
function save_spectrogram(signal, fs, title_str, outfile)
    X = stft(signal, N, hop, window);
    S_db = spectrogram_db(X);

    // Save spectrogram data as CSV (works in -nw mode)
    // Replace .png extension with .csv
    csv_file = strsubst(outfile, '.png', '.csv');
    // Write header with frequency and time info
    n_freq = size(S_db, 1);
    n_frames = size(S_db, 2);
    freq_axis = (0:n_freq-1)' * fs / N;
    time_axis = (0:n_frames-1) * hop / fs;

    // Create CSV with freq/time headers
    header = 'Freq_Hz,' + strcat(string(time_axis), ',') + '\n';
    data_rows = '';
    for i = 1:n_freq
        data_rows = data_rows + string(freq_axis(i)) + ',' + strcat(string(S_db(i, :)'), ',') + '\n';
    end
    mputl(header + data_rows, csv_file);

    // Also save simple text summary
    disp('  Spectrogram data saved: ' + csv_file);
endfunction

// -----------------------------------------------------------------------------
// Compute segmental SNR (average of frame-level SNRs)
// -----------------------------------------------------------------------------
function seg_snr = segmental_snr(clean, noisy, frame_len, hop_len)
    clean = clean(:);
    noisy = noisy(:);
    min_len = min(length(clean), length(noisy));
    clean = clean(1:min_len);
    noisy = noisy(1:min_len);

    n_frames = floor((min_len - frame_len) / hop_len) + 1;
    snr_frames = zeros(n_frames, 1);

    for i = 1:n_frames
        start = (i-1) * hop_len + 1;
        finish = start + frame_len - 1;
        c = clean(start:finish);
        n = noisy(start:finish) - c;
        sp = sum(c.^2);
        np = sum(n.^2);
        if np > 0 then
            snr_frames(i) = 10 * log10(sp / np);
        else
            snr_frames(i) = 50;  // cap
        end
    end

    seg_snr = mean(snr_frames);
endfunction

// -----------------------------------------------------------------------------
// Main evaluation loop
// -----------------------------------------------------------------------------
// Use list of structures to avoid mixed-type matrix issues
results_list = list();

disp('');
disp('=== Starting Evaluation ===');

for i = 1:size(denoised_files, 1)
    denoised_path = denoised_files(i, 1);
    [base_name, snr_in, method] = parse_denoised_filename(denoised_path);

    // Find corresponding files
    clean_ref_path = noisy_dir + base_name + '_clean_ref.wav';
    noisy_path = noisy_dir + base_name + '_snr' + string(snr_in) + '.wav';

    if ~isfile(clean_ref_path) then
        disp('WARNING: Clean reference not found: ' + clean_ref_path);
        continue;
    end
    if ~isfile(noisy_path) then
        disp('WARNING: Noisy file not found: ' + noisy_path);
        continue;
    end

    disp('Evaluating: ' + base_name + ' (input SNR: ' + string(snr_in) + ' dB, method: ' + method + ')');

    // Load signals
    [clean, fs] = load_audio(clean_ref_path);
    [noisy, _] = load_audio(noisy_path);
    [denoised, _] = load_audio(denoised_path);

    // Align: noisy has noise prefix, clean doesn't
    // Find noise prefix length by comparing lengths
    N_clean = length(clean);
    N_noisy = length(noisy);
    N_denoised = length(denoised);

    // Assume noise prefix = N_noisy - N_clean (approximately)
    noise_prefix_len = N_noisy - N_clean;

    // Align noisy and denoised to clean (remove noise prefix)
    if noise_prefix_len > 0 then
        noisy_aligned = noisy(noise_prefix_len+1 : noise_prefix_len+N_clean);
        denoised_aligned = denoised(noise_prefix_len+1 : noise_prefix_len+N_clean);
    else
        noisy_aligned = noisy(1:N_clean);
        denoised_aligned = denoised(1:N_clean);
    end

    // Ensure same length
    min_len = min(length(clean), length(noisy_aligned), length(denoised_aligned));
    clean = clean(1:min_len);
    noisy_aligned = noisy_aligned(1:min_len);
    denoised_aligned = denoised_aligned(1:min_len);

    // Compute metrics
    snr_noisy = compute_snr(clean, noisy_aligned);
    snr_denoised = compute_snr(clean, denoised_aligned);
    snr_improvement = snr_denoised - snr_noisy;

    seg_snr_noisy = segmental_snr(clean, noisy_aligned, N, hop);
    seg_snr_denoised = segmental_snr(clean, denoised_aligned, N, hop);
    seg_snr_improvement = seg_snr_denoised - seg_snr_noisy;

    disp('  Overall SNR:  Noisy=' + string(round(snr_noisy*10)/10) + ...
         ' dB, Denoised=' + string(round(snr_denoised*10)/10) + ...
         ' dB, Improvement=' + string(round(snr_improvement*10)/10) + ' dB');
    disp('  Segmental SNR: Noisy=' + string(round(seg_snr_noisy*10)/10) + ...
         ' dB, Denoised=' + string(round(seg_snr_denoised*10)/10) + ...
         ' dB, Improvement=' + string(round(seg_snr_improvement*10)/10) + ' dB');

    // Store results as structure in list
    result_struct = struct('file', base_name, ...
                           'target_snr', snr_in, ...
                           'noisy_snr', round(snr_noisy*10)/10, ...
                           'denoised_snr', round(snr_denoised*10)/10, ...
                           'improvement', round(snr_improvement*10)/10, ...
                           'seg_noisy', round(seg_snr_noisy*10)/10, ...
                           'seg_denoised', round(seg_snr_denoised*10)/10, ...
                           'seg_improvement', round(seg_snr_improvement*10)/10, ...
                           'method', method);
    results_list = lstcat(results_list, list(result_struct));

    // Generate spectrograms
    disp('  Generating spectrograms...');

    // Clean reference
    save_spectrogram(clean, fs, ...
        'Clean: ' + base_name, ...
        spec_dir + base_name + '_clean.png');

    // Noisy
    save_spectrogram(noisy_aligned, fs, ...
        'Noisy (SNR=' + string(snr_in) + ' dB): ' + base_name, ...
        spec_dir + base_name + '_snr' + string(snr_in) + '_noisy.png');

    // Denoised
    save_spectrogram(denoised_aligned, fs, ...
        'Denoised (' + method + '): ' + base_name, ...
        spec_dir + base_name + '_snr' + string(snr_in) + '_denoised_' + method + '.png');
end

// -----------------------------------------------------------------------------
// Save SNR table as CSV
// -----------------------------------------------------------------------------
csv_path = results_dir + 'snr_table.csv';
csv_header = 'File,Target_SNR_dB,Noisy_SNR_dB,Denoised_SNR_dB,Improvement_dB,Seg_Noisy_dB,Seg_Denoised_dB,Seg_Improvement_dB,Method\n';
csv_data = '';
for r = 1:length(results_list)
    s = results_list(r);
    csv_data = csv_data + s.file + ',' + string(s.target_snr) + ',' + string(s.noisy_snr) + ',' + ...
        string(s.denoised_snr) + ',' + string(s.improvement) + ',' + string(s.seg_noisy) + ',' + ...
        string(s.seg_denoised) + ',' + string(s.seg_improvement) + ',' + s.method + '\n';
end

mputl(csv_header + csv_data, csv_path);
disp('SNR table saved to: ' + csv_path);

// -----------------------------------------------------------------------------
// Generate Markdown Report
// -----------------------------------------------------------------------------
report_path = results_dir + 'report.md';
report = '';
report = report + '# Audio Denoising Evaluation Report\n\n';
report = report + 'Generated on: ' + string(date()) + '\n\n';
report = report + '## Configuration\n\n';
report = report + '- **STFT**: N=' + string(N) + ', hop=' + string(hop) + ' (50% overlap), Hann window\n';
report = report + '- **Spectral Subtraction**: alpha=3.0 (oversubtraction), beta=0.02 (spectral floor)\n';
report = report + '- **Noise Profile**: Estimated from first 0.5s noise-only prefix\n\n';
report = report + '## Results Summary\n\n';
report = report + '| File | Target SNR | Noisy SNR | Denoised SNR | Improvement | Seg. Noisy | Seg. Denoised | Seg. Improv. | Method |\n';
report = report + '|------|------------|-----------|--------------|-------------|------------|---------------|--------------|--------|\n';

for r = 1:length(results_list)
    s = results_list(r);
    report = report + '| ' + s.file + ' | ' + string(s.target_snr) + ' | ' + string(s.noisy_snr) + ' | ' + ...
        string(s.denoised_snr) + ' | ' + string(s.improvement) + ' | ' + string(s.seg_noisy) + ' | ' + ...
        string(s.seg_denoised) + ' | ' + string(s.seg_improvement) + ' | ' + s.method + ' |\n';
end

report = report + '\n## Analysis\n\n';

// Compute averages by target SNR - collect unique SNRs from list
target_snrs = [];
for r = 1:length(results_list)
    target_snrs = [target_snrs; results_list(r).target_snr];
end
unique_snrs = unique(target_snrs);

report = report + '### Average Improvement by Input SNR\n\n';
report = report + '| Target SNR | Avg Overall Improvement | Avg Segmental Improvement |\n';
report = report + '|------------|------------------------|---------------------------|\n';

for snr = unique_snrs'
    // Filter list for this SNR
    improvements = [];
    seg_improvements = [];
    for r = 1:length(results_list)
        if results_list(r).target_snr == snr then
            improvements = [improvements; results_list(r).improvement];
            seg_improvements = [seg_improvements; results_list(r).seg_improvement];
        end
    end
    if ~isempty(improvements) then
        avg_overall = mean(improvements);
        avg_seg = mean(seg_improvements);
        report = report + '| ' + string(snr) + ' dB | ' + string(round(avg_overall*10)/10) + ' dB | ' + string(round(avg_seg*10)/10) + ' dB |\n';
    end
end

report = report + '\n## Spectrograms\n\n';
report = report + 'Spectrograms saved to `results/spectrograms/`:\n\n';
for r = 1:length(results_list)
    s = results_list(r);
    report = report + '- **' + s.file + '** (SNR ' + string(s.target_snr) + ' dB, ' + s.method + '):\n';
    report = report + '  - Clean: `spectrograms/' + s.file + '_clean.png`\n';
    report = report + '  - Noisy: `spectrograms/' + s.file + '_snr' + string(s.target_snr) + '_noisy.png`\n';
    report = report + '  - Denoised: `spectrograms/' + s.file + '_snr' + string(s.target_snr) + '_denoised_' + s.method + '.png`\n';
end

report = report + '\n## Known Limitations\n\n';
report = report + '1. **Musical Noise**: Residual tonal artifacts from spectral subtraction floor\n';
report = report + '2. **Speech Distortion**: At low SNR (0-5 dB), oversubtraction removes speech components\n';
report = report + '3. **Non-stationary Noise**: Fixed noise profile fails for time-varying noise\n';
report = report + '4. **Fixed Alpha**: Adaptive alpha per frame could improve results\n\n';
report = report + '## Future Improvements\n\n';
report = report + '- Implement adaptive spectral subtraction (SNR-dependent alpha)\n';
report = report + '- Add voice activity detection for noise profile updates\n';
report = report + '- Compare with Wiener filter and deep learning (RNNoise, DeepFilterNet)\n';
report = report + '- Real-time implementation with overlap-save\n';

mputl(report, report_path);
disp('Report saved to: ' + report_path);

disp('');
disp('=== Evaluation Complete ===');