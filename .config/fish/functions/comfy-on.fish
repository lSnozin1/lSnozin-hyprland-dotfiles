function comfy-on --description "Start ComfyUI with Anima Studio on 127.0.0.1:8188"
    if type -q ollama
        set -l ollama_loaded (ollama ps 2>/dev/null | tail -n +2 | string match -r '\S')
        if test (count $ollama_loaded) -gt 0
            echo "Warning: Ollama currently has model(s) loaded in VRAM:" >&2
            ollama ps >&2
            echo "Consider stopping Ollama (ai-off) if you run into VRAM pressure." >&2
            echo "" >&2
        end
    end

    echo "Anima Studio: http://127.0.0.1:8188/anima-studio"
    echo "ComfyUI:      http://127.0.0.1:8188"
    echo "Outputs:      /home/lsnozin/Pictures/ComfyUI"
    echo "Press Ctrl+C to stop."
    echo ""

    mkdir -p /home/lsnozin/Pictures/ComfyUI
    /home/lsnozin/.local/share/ComfyUI/.venv/bin/python /home/lsnozin/.local/share/ComfyUI/main.py --listen 127.0.0.1 --port 8188 --output-directory /home/lsnozin/Pictures/ComfyUI $argv
end
