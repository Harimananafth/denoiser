// =============================================================================
// lib_audio.sci — Audio I/O and basic signal processing utilities for Scilab
// =============================================================================
// Provides: load_audio, save_audio, add_noise, compute_snr, hann_window
//           convert_audio (uses ffmpeg if available for MP3/FLAC/OGG/etc.)
// Dependencies: Scilab built-ins (wavread, savewave, grand, norm)
// =============================================================================

// -----------------------------------------------------------------------------
// Convert audio to WAV using ffmpeg (if available)
// Supports: MP3, FLAC, OGG, M4A, AAC, WMA, etc.
// Returns: path to temporary WAV file, or original filename if already WAV or ffmpeg unavailable
// -----------------------------------------------------------------------------
function wav_path = convert_to_wav(input_file)
    // If already WAV, return as-is
    [_, _, ext] = fileparts(input_file);
    ext = convstr(ext, 'l');
    if ext == '.wav' | ext == '.wave' then
        wav_path = input_file;
        return;
    end

    // Check if ffmpeg is available
    [status, output] = unix_g('which ffmpeg 2>/dev/null');
    if status ~= 0 | isempty(strtrim(output)) then
        warning('ffmpeg not found — only WAV files supported. Install ffmpeg for MP3/FLAC/OGG support.');
        wav_path = input_file;
        return;
    end

    // Create temporary WAV file
    tmp_name = 'tmp_convert_' + string(rand(1,1)*1e6) + '.wav';
    tmp_path = TMPDIR + '/' + tmp_name;

    // Convert using ffmpeg: force mono, 16-bit PCM, preserve sample rate
    cmd = 'ffmpeg -y -i "' + input_file + '" -ac 1 -c:a pcm_s16le "' + tmp_path + '" 2>/dev/null';
    [status, output] = unix_g(cmd);

    if status == 0 & isfile(tmp_path) then
        wav_path = tmp_path;
        disp('Converted ' + input_file + ' -> ' + tmp_path + ' (using ffmpeg)');
    else
        warning('ffmpeg conversion failed for ' + input_file + '. Trying to load as WAV...');
        wav_path = input_file;
    end
endfunction

// -----------------------------------------------------------------------------
// Load audio file (WAV, or MP3/FLAC/OGG/etc. if ffmpeg available)
// Returns: [signal, fs] where signal is column vector (N x 1), fs is sample rate
// -----------------------------------------------------------------------------
function [signal, fs] = load_audio(filename)
    // Convert to WAV if needed (uses ffmpeg for non-WAV formats)
    wav_file = convert_to_wav(filename);

    [y, Fs, bits] = wavread(wav_file);
    // Ensure column vector (N x 1), take first channel if stereo
    if size(y, 1) > 1 then
        signal = y(1, :)';  // first channel, transpose to column
    else
        signal = y(:);      // already column vector
    end
    fs = Fs;

    // Clean up temp file if created
    if wav_file ~= filename & isfile(wav_file) then
        deletefile(wav_file);
    end
endfunction

// -----------------------------------------------------------------------------
// Save audio file (WAV)
// signal: column vector (N x 1) or row vector (1 x N), values in [-1, 1]
// fs: sample rate in Hz
// -----------------------------------------------------------------------------
function save_audio(filename, signal, fs)
    // Ensure row vector for savewave
    if size(signal, 1) > 1 then
        x = signal';
    else
        x = signal;
    end
    // Clip to [-1, 1] to avoid distortion
    x = max(min(x, 1), -1);
    savewave(filename, x, fs);
endfunction

// -----------------------------------------------------------------------------
// Generate Hann window (COLA-compliant for 50% overlap)
// N: window length (FFT size)
// Returns: column vector (N x 1)
// -----------------------------------------------------------------------------
function w = hann_window(N)
    n = (0:N-1)';
    w = 0.5 * (1 - cos(2 * %pi * n / (N - 1)));
endfunction

// -----------------------------------------------------------------------------
// Compute SNR in dB between clean and noisy signals
// Both signals must be same length (column vectors)
// -----------------------------------------------------------------------------
function snr_db = compute_snr(clean, noisy)
    // Ensure column vectors
    clean = clean(:);
    noisy = noisy(:);

    // Align lengths
    min_len = min(length(clean), length(noisy));
    clean = clean(1:min_len);
    noisy = noisy(1:min_len);

    noise = noisy - clean;
    signal_power = sum(clean .^ 2);
    noise_power = sum(noise .^ 2);

    if noise_power == 0 then
        snr_db = 100;  // effectively infinite
    else
        snr_db = 10 * log10(signal_power / noise_power);
    end
endfunction

// -----------------------------------------------------------------------------
// Add white Gaussian noise to clean signal at target SNR
// Returns: [noisy_signal, noise_only_segment]
//   noisy_signal: clean + noise, with noise_only_segment prepended
//   noise_only_segment: pure noise of specified duration (for noise profiling)
// -----------------------------------------------------------------------------
function [noisy, noise_segment] = add_noise(clean, target_snr_db, noise_duration)
    // Default noise duration: 0.5 seconds
    if argn(2) < 3 then
        noise_duration = 0.5;
    end

    // Ensure column vector
    clean = clean(:);
    N_clean = length(clean);

    // Load sample rate from global or infer (assume 16000 if not set)
    // Note: In practice, pass fs as argument or use global
    if exists('fs_global') then
        fs = fs_global;
    else
        fs = 16000;  // default
    end

    // Number of noise samples for the prefix
    N_noise_prefix = round(noise_duration * fs);

    // Total noise needed: prefix + clean length
    N_noise_total = N_noise_prefix + N_clean;

    // Generate white Gaussian noise
    noise = grand(1, N_noise_total, "nor", 0, 1)';

    // Scale noise to achieve target SNR
    // SNR = 10*log10(P_signal / P_noise) => P_noise = P_signal / 10^(SNR/10)
    signal_power = sum(clean .^ 2) / N_clean;
    target_noise_power = signal_power / (10^(target_snr_db / 10));
    current_noise_power = sum(noise .^ 2) / N_noise_total;

    if current_noise_power > 0 then
        noise = noise * sqrt(target_noise_power / current_noise_power);
    end

    // Split noise: prefix + tail (aligned with clean)
    noise_prefix = noise(1:N_noise_prefix);
    noise_tail = noise(N_noise_prefix+1:N_noise_total);

    // Create noisy signal: noise_prefix + (clean + noise_tail)
    noisy = [noise_prefix; clean + noise_tail];

    // Return noise segment for profiling (use the prefix)
    noise_segment = noise_prefix;
endfunction

// -----------------------------------------------------------------------------
// Normalize signal to [-1, 1] range
// -----------------------------------------------------------------------------
function y = normalize_signal(x)
    x = x(:);
    max_val = max(abs(x));
    if max_val > 0 then
        y = x / max_val;
    else
        y = x;
    end
endfunction

// -----------------------------------------------------------------------------
// Frame signal into overlapping frames
// Returns matrix (frame_len x n_frames)
// -----------------------------------------------------------------------------
function frames = frame_signal(signal, frame_len, hop_len, window)
    signal = signal(:);
    N = length(signal);

    if nargin < 4 then
        window = hann_window(frame_len);
    end

    n_frames = floor((N - frame_len) / hop_len) + 1;
    frames = zeros(frame_len, n_frames);

    for i = 1:n_frames
        start_idx = (i-1) * hop_len + 1;
        end_idx = start_idx + frame_len - 1;
        if end_idx <= N
            frames(:, i) = signal(start_idx:end_idx) .* window;
        else
            // Zero-pad last frame
            frames(1:N-start_idx+1, i) = signal(start_idx:N) .* window(1:N-start_idx+1);
        end
    end
endfunction

// -----------------------------------------------------------------------------
// Overlap-add reconstruction from frames
// frames: matrix (frame_len x n_frames)
// Returns reconstructed signal (column vector)
// -----------------------------------------------------------------------------
function signal = overlap_add(frames, hop_len, window, signal_len)
    frame_len = size(frames, 1);
    n_frames = size(frames, 2);

    if nargin < 4 then
        signal_len = (n_frames - 1) * hop_len + frame_len;
    end

    signal = zeros(signal_len, 1);
    window_sum = zeros(signal_len, 1);

    for i = 1:n_frames
        start_idx = (i-1) * hop_len + 1;
        end_idx = min(start_idx + frame_len - 1, signal_len);
        frame_end = end_idx - start_idx + 1;

        signal(start_idx:end_idx) = signal(start_idx:end_idx) + frames(1:frame_end, i);
        window_sum(start_idx:end_idx) = window_sum(start_idx:end_idx) + window(1:frame_end);
    end

    // Normalize by window sum (COLA constraint)
    eps = 1e-10;
    signal = signal ./ max(window_sum, eps);
endfunction