// =============================================================================
// generate_test_signal.sce — Generate synthetic clean audio for testing
// =============================================================================
// Creates test signals: speech-like chirp, multi-tone, modulated signal
// Saves to data/clean/
// =============================================================================

exec('lib_audio.sci', -1);

clean_dir = 'data/clean/';
if ~isdir(clean_dir) then mkdir(clean_dir); end

fs = 16000;  // 16 kHz sample rate
duration = 3.0;  // seconds
N = duration * fs;
t = (0:N-1)' / fs;

// -----------------------------------------------------------------------------
// Test 1: Speech-like chirp (formant simulation)
// -----------------------------------------------------------------------------
disp('Generating speech-like chirp...');
// Formants: F1=700, F2=1220, F3=2600 Hz (typical vowel /a/)
// Time-varying to simulate speech
f1 = 700 + 100 * sin(2*%pi*0.5*t);  // Slow modulation
f2 = 1220 + 150 * sin(2*%pi*0.3*t);
f3 = 2600 + 200 * sin(2*%pi*0.7*t);

// Amplitude envelope (simulate syllables)
env = 0.5 + 0.5 * sin(2*%pi*2*t) .* (sin(2*%pi*2*t) > 0);
env = env .* (0.2 + 0.8 * exp(-t/2));  // Decay

// Generate formants
s1 = env .* sin(2*%pi*cumsum(f1)/fs);
s2 = 0.6 * env .* sin(2*%pi*cumsum(f2)/fs);
s3 = 0.3 * env .* sin(2*%pi*cumsum(f3)/fs);

speech_like = s1 + s2 + s3;
speech_like = normalize_signal(speech_like);

save_audio(clean_dir + 'test_speech_chirp.wav', speech_like, fs);
disp('  Saved: test_speech_chirp.wav');

// -----------------------------------------------------------------------------
// Test 2: Multi-tone harmonic complex
// -----------------------------------------------------------------------------
disp('Generating multi-tone harmonic...');
f0 = 200;  // Fundamental
harmonics = 1:8;
amps = 1 ./ harmonics;  // 1/n decay

multi_tone = zeros(N, 1);
for k = 1:length(harmonics)
    multi_tone = multi_tone + amps(k) * sin(2*%pi*harmonics(k)*f0*t);
end

// Add amplitude modulation (tremolo)
mod_freq = 5;  // 5 Hz tremolo
multi_tone = multi_tone .* (0.5 + 0.5 * sin(2*%pi*mod_freq*t));

// Add envelope
multi_tone = multi_tone .* (0.2 + 0.8 * exp(-t/1.5));
multi_tone = normalize_signal(multi_tone);

save_audio(clean_dir + 'test_multi_tone.wav', multi_tone, fs);
disp('  Saved: test_multi_tone.wav');

// -----------------------------------------------------------------------------
// Test 3: Frequency sweep (chirp)
// -----------------------------------------------------------------------------
disp('Generating linear chirp...');
f_start = 200;
f_end = 4000;
chirp = sin(2*%pi*(f_start*t + (f_end-f_start)/(2*duration)*t.^2));

// Envelope
chirp = chirp .* (0.2 + 0.8 * exp(-t/2));
chirp = normalize_signal(chirp);

save_audio(clean_dir + 'test_chirp.wav', chirp, fs);
disp('  Saved: test_chirp.wav');

// -----------------------------------------------------------------------------
// Test 4: AM-modulated carrier (simulated voiced speech)
// -----------------------------------------------------------------------------
disp('Generating AM-modulated signal...');
fc = 1000;  // Carrier
fm = 4;     // Modulation (syllable rate)
am_signal = (1 + 0.8*sin(2*%pi*fm*t)) .* sin(2*%pi*fc*t);

// Add formants via filtering simulation (add harmonics)
for h = 2:5
    am_signal = am_signal + (1/h) * (1 + 0.8*sin(2*%pi*fm*t)) .* sin(2*%pi*h*fc*t);
end

am_signal = am_signal .* (0.2 + 0.8 * exp(-t/2));
am_signal = normalize_signal(am_signal);

save_audio(clean_dir + 'test_am_modulated.wav', am_signal, fs);
disp('  Saved: test_am_modulated.wav');

// -----------------------------------------------------------------------------
// Summary
// -----------------------------------------------------------------------------
disp('');
disp('=== Test signals generated ===');
disp('Sample rate: ' + string(fs) + ' Hz');
disp('Duration: ' + string(duration) + ' s');
disp('Files in ' + clean_dir + ':');
files = listfiles(clean_dir + '*.wav');
// listfiles returns column vector of strings -> use (i,1) indexing
for i = 1:size(files, 1)
    disp('  ' + files(i, 1));
end