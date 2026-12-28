cd /tmp/claude-0/film; rm -f out/f_full_* out/*.ok out/FILM.mp4
python3 film.py full audio > out/fa.log 2>&1
seq 0 15 | xargs -P 4 -I{} sh -c 'python3 film.py full seg {} 16 > out/fl_{}.log 2>&1'
for i in $(seq -w 0 15); do echo "file 'f_full_$i.mp4'"; done > out/full.txt
ffmpeg -v error -y -f concat -safe 0 -i out/full.txt -i out/f_full.wav -c:v copy -af loudnorm=I=-15:TP=-1.5:LRA=11 -ar 48000 -c:a aac -b:a 256k -movflags +faststart -shortest out/FILM.mp4 && touch out/fin_ok
