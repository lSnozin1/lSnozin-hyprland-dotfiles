function ai-status --description "Show ollama.service state, loaded models, and installed models"
    set -l active (systemctl is-active ollama.service 2>/dev/null)
    set -l enabled (systemctl is-enabled ollama.service 2>/dev/null)
    echo "Service: $active (boot: $enabled)"

    if test "$active" = active
        echo ""
        echo "Loaded models (ollama ps):"
        ollama ps
        echo ""
        echo "Available models (ollama list):"
        ollama list
    end
end
