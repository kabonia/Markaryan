cd /tmp/claude-0/s/460156143347/scratchpad/wt/film
for p in ${@:-3a 3b 3c 3d}; do git fetch -q --depth 1 origin +ui-shots-film-$p:refs/film/$p 2>/dev/null && git archive refs/film/$p | tar x -C /tmp/claude-0/film/raw && echo "$p готово"; done; ls /tmp/claude-0/film/raw | wc -l
