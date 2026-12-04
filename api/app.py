#!/usr/bin/env python3
"""
Flask API for audio file transport (upload/download)
Used by Scilab scripts to send noisy files and retrieve denoised files.
"""

import os
import uuid
from pathlib import Path
from flask import Flask, request, jsonify, send_file, abort
from werkzeug.utils import secure_filename

app = Flask(__name__)

# Configuration
UPLOAD_FOLDER = Path(__file__).parent / 'uploads'
ALLOWED_EXTENSIONS = {'wav', 'wave'}
MAX_FILE_SIZE = 50 * 1024 * 1024  # 50 MB

UPLOAD_FOLDER.mkdir(exist_ok=True)

def allowed_file(filename):
    return '.' in filename and filename.rsplit('.', 1)[1].lower() in ALLOWED_EXTENSIONS

@app.route('/health', methods=['GET'])
def health_check():
    """Health check endpoint"""
    return jsonify({'status': 'ok', 'service': 'audio-transport-api'})

@app.route('/upload', methods=['POST'])
def upload_file():
    """
    Upload a WAV file
    Form field: 'file'
    Returns: JSON with file_id for download
    """
    if 'file' not in request.files:
        return jsonify({'error': 'No file part in request'}), 400

    file = request.files['file']
    if file.filename == '':
        return jsonify({'error': 'No file selected'}), 400

    if not allowed_file(file.filename):
        return jsonify({'error': 'Invalid file type. Only .wav files allowed.'}), 400

    # Generate unique ID
    file_id = str(uuid.uuid4())
    ext = file.filename.rsplit('.', 1)[1].lower()
    saved_filename = f"{file_id}.{ext}"
    save_path = UPLOAD_FOLDER / saved_filename

    file.save(save_path)

    return jsonify({
        'file_id': file_id,
        'filename': secure_filename(file.filename),
        'size': save_path.stat().st_size,
        'download_url': f'/download/{file_id}'
    })

@app.route('/download/<file_id>', methods=['GET'])
def download_file(file_id):
    """
    Download a file by ID
    Returns the WAV file as attachment
    """
    # Find file with matching UUID prefix
    matches = list(UPLOAD_FOLDER.glob(f"{file_id}.*"))
    if not matches:
        abort(404, description="File not found")

    file_path = matches[0]
    return send_file(
        file_path,
        mimetype='audio/wav',
        as_attachment=True,
        download_name=file_path.name
    )

@app.route('/list', methods=['GET'])
def list_files():
    """List all uploaded files"""
    files = []
    for f in UPLOAD_FOLDER.iterdir():
        if f.is_file():
            stat = f.stat()
            files.append({
                'filename': f.name,
                'size': stat.st_size,
                'modified': stat.st_mtime
            })
    return jsonify({'files': files})

@app.route('/delete/<file_id>', methods=['DELETE'])
def delete_file(file_id):
    """Delete a file by ID"""
    matches = list(UPLOAD_FOLDER.glob(f"{file_id}.*"))
    if not matches:
        abort(404, description="File not found")

    file_path = matches[0]
    file_path.unlink()
    return jsonify({'status': 'deleted', 'file_id': file_id})

if __name__ == '__main__':
    import argparse
    parser = argparse.ArgumentParser(description='Audio Transport API')
    parser.add_argument('--host', default='0.0.0.0', help='Host to bind to')
    parser.add_argument('--port', type=int, default=5000, help='Port to bind to')
    parser.add_argument('--debug', action='store_true', help='Enable debug mode')
    args = parser.parse_args()

    print(f"Starting Audio Transport API on {args.host}:{args.port}")
    print(f"Upload folder: {UPLOAD_FOLDER.absolute()}")
    app.run(host=args.host, port=args.port, debug=args.debug)