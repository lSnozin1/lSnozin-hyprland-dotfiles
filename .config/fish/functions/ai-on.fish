function ai-on --description "Start ollama.service and verify local API readiness"
    sudo systemctl start ollama.service; or return 1

    for i in (seq 1 20)
        if curl -fsS http://127.0.0.1:11434/api/version >/dev/null 2>&1
            set -l ver (curl -fsS http://127.0.0.1:11434/api/version)
            echo "ollama.service is active ($ver)"
            return 0
        end
        sleep 0.25
    end

    echo "ollama.service started, but http://127.0.0.1:11434/api/version did not respond in time" >&2
    return 1
end
