// =============================================================================
// run_pipeline.sce — Full pipeline runner
// =============================================================================
// Executes: generate_test_signal -> emit_noisy -> denoise -> evaluate
// =============================================================================

disp('========================================');
disp('  AUDIO DENOISING PIPELINE - Scilab');
disp('========================================');
disp('');

// Step 1: Generate test signals
disp('STEP 1: Generating clean test signals...');
exec('generate_test_signal.sce', -1);
disp('');

// Step 2: Add noise at multiple SNRs
disp('STEP 2: Adding noise at multiple SNR levels...');
exec('emit_noisy.sce', -1);
disp('');

// Step 3: Denoise (fixed alpha)
disp('STEP 3: Denoising with spectral subtraction (fixed alpha)...');
exec('denoise.sce', -1);
disp('');

// Step 4: Denoise (adaptive alpha) - optional
disp('STEP 4: Denoising with adaptive spectral subtraction...');
// Temporarily modify denoise.sce method to 'adaptive'
// We'll create a variant
exec('denoise_adaptive.sce', -1);
disp('');

// Step 5: Evaluate
disp('STEP 5: Evaluating results...');
exec('evaluate.sce', -1);
disp('');

disp('========================================');
disp('  PIPELINE COMPLETE');
disp('========================================');
disp('Results in: results/');
disp('  - snr_table.csv');
disp('  - report.md');
disp('  - spectrograms/');