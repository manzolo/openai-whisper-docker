# Backlog

## Miglioramenti pianificati

Dalla review del progetto del 2026-07-05. Fatti (in attesa di commit/push): LICENSE MIT, pin `openai-whisper==20250625` + label OCI nel Dockerfile, publish automatico su GHCR (`ghcr.io/manzolo/openai-whisper-docker`, tag `latest` + data) nel workflow CI.

### Priorità media
- [x] Variante immagine CPU-only: `ARG TORCH_VARIANT=cpu` (torch da `https://download.pytorch.org/whl/cpu`) → immagine da ~13 GB a ~3,5 GB, tag `:cpu` e `:cpu-<data>` su GHCR — fatto 2026-07-05
- [x] Test end-to-end in CI: trascrizione reale con modello `tiny` su audio parlato generato con espeak-ng, su entrambe le immagini (default e cpu) — fatto 2026-07-05
- [x] (fatto 2026-12-13) Smoke test dell'immagine pubblicata: step (o job) post-publish che fa `docker pull ghcr.io/manzolo/openai-whisper-docker:latest` e verifica `whisper --help`, così da validare esattamente ciò che gli utenti scaricano (manifest, label, push andato a buon fine) e non solo la build locale
- [x] (fatto 2026-12-13: `ENV HOME=/root` e cache scrivibile nell'immagine, `--user` nel README e di default nello script bash) Output come non-root: `user: "${UID}:${GID}"` nel compose (spostando la cache modelli fuori da `/root/.cache/whisper`) — oggi le trascrizioni in `audio-files/` appartengono a root sull'host

### Priorità bassa
- [ ] `ENTRYPOINT ["whisper"]` al posto di `CMD` per non ripetere `whisper` nei comandi (breaking change: aggiornare README/CLAUDE.md insieme)
- [ ] Rimuovere `python3-venv` dal Dockerfile (installato ma mai usato) oppure usare un venv vero al posto di `--break-system-packages`
- [ ] Deduplicare README/CLAUDE.md: README come fonte di verità, CLAUDE.md più snello

## Script di trascrizione in blocco

Arrivati con la PR #4 di LightVolk (2026-06-23), entrati in `main` il 2026-12-13 con la PR #5, che ne ha
preso solo i due script con lui come coautore; la #4 è stata chiusa rimandando alla #5. Comportamento e
limiti noti: `docs/batch-transcription.md`. Test: `tests/run-tests.sh`.

Aperto:
- [ ] Provare `transcribe-audio-files.ps1` su Windows vero (PowerShell 5.1 e 7): finora solo `pwsh` su Linux, e l'interruzione con Ctrl+C non è mai stata provata
- [ ] Scaricamento del modello in parallelo al primo avvio (`MAX_PARALLEL` > 1 con `./models` vuota): oggi è un limite dichiarato
- [ ] Blocco non atomico su Windows (`New-Item` non è esclusivo): oggi è un limite dichiarato
- [ ] «Già trascritto» = il file esiste: un `all` dopo un `txt` salta, un file scritto a metà resta per buono
