// =============================================================================
// lib_stft.sci — Short-Time Fourier Transform with Overlap-Add (OLA) for Scilab
// =============================================================================
// Provides: stft, istft, spectrogram_db
// Implements COLA-compliant STFT/ISTFT pair for perfect reconstruction
// Dependencies: lib_audio.sci (hann_window, frame_signal, overlap_add)
// =============================================================================

// -----------------------------------------------------------------------------
// Short-Time Fourier Transform (STFT)
// signal: column vector (N x 1)
// N: FFT size (default 1024)
// hop: hop size (default N/2 = 512 for 50% overlap)
// window: analysis window (default Hann)
// Returns: complex spectrogram matrix (F x T) where F = N/2+1, T = n_frames
// -----------------------------------------------------------------------------
function X = stft(signal, N, hop, window)
    // Default parameters
    if argn(2) < 2 then N = 1024; end
    if argn(2) < 3 then hop = N/2; end
    if argn(2) < 4 then window = hann_window(N); end

    signal = signal(:);
    window = window(:);

    // Frame the signal
    frames = frame_signal(signal, N, hop, window);

    // Apply FFT to each frame
    n_frames = size(frames, 2);
    F = N/2 + 1;  // Only positive frequencies (real input -> conjugate symmetric)
    X = zeros(F, n_frames) + %i * zeros(F, n_frames);

    for t = 1:n_frames
        fft_full = fft(frames(:, t), -1);  // -1 for forward FFT, returns N complex
        X(:, t) = fft_full(1:F);           // Keep only positive frequencies (DC to Nyquist)
    end
endfunction

// -----------------------------------------------------------------------------
// Inverse STFT (ISTFT) with Overlap-Add reconstruction
// X: complex spectrogram (F x T) from stft()
// N: FFT size (must match stft)
// hop: hop size (must match stft)
// window: synthesis window (default Hann, same as analysis for COLA)
// signal_len: desired output length (optional)
// Returns: reconstructed time-domain signal (column vector)
// -----------------------------------------------------------------------------
function signal = istft(X, N, hop, window, signal_len)
    // Default parameters
    if argn(2) < 2 then N = 1024; end
    if argn(2) < 3 then hop = N/2; end
    if argn(2) < 4 then window = hann_window(N); end

    F = size(X, 1);
    n_frames = size(X, 2);

    // Expected F = N/2 + 1
    if F ~= N/2 + 1 then
        error("ISTFT: X has " + string(F) + " frequency bins, expected " + string(N/2+1) + " for N=" + string(N));
    end

    window = window(:);

    // Reconstruct full spectrum (conjugate symmetry for real signal)
    X_full = zeros(N, n_frames) + %i * zeros(N, n_frames);
    X_full(1:F, :) = X;

    // Add conjugate symmetric negative frequencies (skip DC and Nyquist)
    for k = 2:F-1
        X_full(N - k + 2, :) = conj(X(k, :));
    end

    // IFFT each frame
    frames = zeros(N, n_frames);
    for t = 1:n_frames
        frames(:, t) = real(fft(X_full(:, t), 1));  // 1 for inverse FFT
    end

    // Overlap-add reconstruction
    if argn(2) < 5 then
        signal_len = (n_frames - 1) * hop + N;
    end

    signal = overlap_add(frames, hop, window, signal_len);
endfunction

// -----------------------------------------------------------------------------
// Compute magnitude spectrogram in dB for visualization
// X: complex spectrogram from stft()
// Returns: magnitude in dB (F x T)
// -----------------------------------------------------------------------------
function S_db = spectrogram_db(X, ref)
    // Magnitude
    S = abs(X);

    // Reference value for dB scaling (default: max)
    if argn(2) < 2 then
        ref = max(S);
    end

    // Convert to dB with floor at -120 dB
    S_db = 20 * log10(max(S, ref * 1e-6));
endfunction

// -----------------------------------------------------------------------------
// Compute power spectrogram (for noise estimation)
// X: complex spectrogram from stft()
// Returns: power spectrum (F x T) = |X|^2
// -----------------------------------------------------------------------------
function P = spectrogram_power(X)
    P = abs(X) .^ 2;
endfunction

// -----------------------------------------------------------------------------
// Estimate noise power profile from noise-only frames
// X: complex spectrogram (F x T)
// noise_frames: number of initial frames containing only noise
// Returns: noise power profile (F x 1) = mean over noise frames
// -----------------------------------------------------------------------------
function Pn = estimate_noise_profile(X, noise_frames)
    if argn(2) < 2 then
        noise_frames = min(10, size(X, 2));  // default: first 10 frames
    end

    P = spectrogram_power(X);
    nf = min(noise_frames, size(P, 2));
    Pn = mean(P(:, 1:nf), 'c');  // mean across columns (time), result is column vector
endfunction

// -----------------------------------------------------------------------------
// Spectral subtraction with oversubtraction and spectral floor
// X: noisy complex spectrogram (F x T)
// Pn: noise power profile (F x 1)
// alpha: oversubtraction factor (default 3.0, range 2-4)
// beta: spectral floor factor (default 0.02)
// Returns: denoised complex spectrogram (F x T), gain matrix (F x T)
// -----------------------------------------------------------------------------
function [X_denoised, G] = spectral_subtraction(X, Pn, alpha, beta)
    if argn(2) < 3 then alpha = 3.0; end
    if argn(2) < 4 then beta = 0.02; end

    F = size(X, 1);
    T = size(X, 2);

    // Noisy power spectrum
    Y = abs(X) .^ 2;  // F x T

    // Ensure Pn is column vector
    Pn = Pn(:);

    // Expand Pn to match time frames
    Pn_mat = Pn * ones(1, T);  // F x T

    // Oversubtraction with spectral floor
    // S_est = max(Y - alpha*Pn, beta*Pn)
    S_est = max(Y - alpha * Pn_mat, beta * Pn_mat);

    // Wiener-like gain (0 to 1)
    eps = 1e-10;
    G = sqrt(S_est ./ (Y + eps));  // F x T

    // Apply gain to complex spectrum (preserve phase)
    X_denoised = G .* X;

    // Ensure gain is bounded
    G = max(min(G, 1), 0);
endfunction

// -----------------------------------------------------------------------------
// Adaptive spectral subtraction: alpha varies with frame SNR
// X: noisy complex spectrogram (F x T)
// Pn: noise power profile (F x 1)
// alpha_min: minimum alpha (high SNR)
// alpha_max: maximum alpha (low SNR)
// beta: spectral floor factor
// Returns: denoised spectrogram, gain matrix, alpha per frame
// -----------------------------------------------------------------------------
function [X_denoised, G, alpha_frame] = adaptive_spectral_subtraction(X, Pn, alpha_min, alpha_max, beta)
    if argn(2) < 3 then alpha_min = 1.0; end
    if argn(2) < 4 then alpha_max = 4.0; end
    if argn(2) < 5 then beta = 0.02; end

    F = size(X, 1);
    T = size(X, 2);

    Y = abs(X) .^ 2;
    Pn = Pn(:);
    Pn_mat = Pn * ones(1, T);

    // Estimate frame-level a-posteriori SNR: sum(Y) / sum(Pn)
    snr_frame = sum(Y, 'r') ./ (sum(Pn_mat, 'r') + 1e-10);  // 1 x T
    snr_db = 10 * log10(max(snr_frame, 1e-10));

    // Adaptive alpha: piecewise linear (based on Berouti et al.)
    alpha_frame = zeros(1, T);
    for t = 1:T
        g = snr_db(t);
        if g <= -5 then
            alpha_frame(t) = alpha_max;
        elseif g >= 20 then
            alpha_frame(t) = alpha_min;
        else
            // Linear interpolation: alpha = -6.25/25 * g + 6
            alpha_frame(t) = -0.25 * g + 5.75;  // approx formula
        end
    end

    // Apply per-frame alpha
    S_est = zeros(F, T);
    for t = 1:T
        S_est(:, t) = max(Y(:, t) - alpha_frame(t) * Pn, beta * Pn);
    end

    eps = 1e-10;
    G = sqrt(S_est ./ (Y + eps));
    G = max(min(G, 1), 0);

    X_denoised = G .* X;
endfunction

// -----------------------------------------------------------------------------
// Wiener filter gain (alternative to spectral subtraction)
// X: noisy complex spectrogram (F x T)
// Pn: noise power profile (F x 1)
// Returns: denoised spectrogram, gain matrix
// -----------------------------------------------------------------------------
function [X_wiener, G_wiener] = wiener_filter(X, Pn)
    F = size(X, 1);
    T = size(X, 2);

    Y = abs(X) .^ 2;
    Pn = Pn(:);
    Pn_mat = Pn * ones(1, T);

    // Wiener gain: H = S / (S + N) = (Y - N) / Y ≈ max(Y - N, 0) / Y
    // More conservative: H = Y / (Y + N) for SNR > 0
    SNR = max(Y ./ (Pn_mat + 1e-10) - 1, 0);
    G_wiener = SNR ./ (SNR + 1);

    X_wiener = G_wiener .* X;
endfunction