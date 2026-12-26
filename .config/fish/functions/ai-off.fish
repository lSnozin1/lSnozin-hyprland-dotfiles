function ai-off --description "Stop ollama.service to free VRAM and RAM"
    sudo systemctl stop ollama.service; or return 1
    echo "ollama.service stopped"
end
