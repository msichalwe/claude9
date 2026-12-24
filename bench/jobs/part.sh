cd "$(dirname "$0")"; T=$PWD
export CLAUDE9_TEST=1 CLAUDE9_CLAUDE=$T/claude CFFIXED_USER_HOME=$T/tmp/home C9_STUB=$T/tmp/stub C9_DIR=$T/tmp
for s in ${SETS:-first second third crash after broken}; do
  [ $s = after ] || rm -rf tmp/home tmp/stub tmp/project tmp/theirs tmp/person tmp/hold
  mkdir -p tmp/home
  if [ $s = broken ]; then W="tmp/home/Library/Application Support/Claude9/Workspace"; mkdir -p "$W"; printf '{"next":7,"jobs":[{' > "$W/jobs.json"; fi
  ./tmp/jobtest $s; echo "exit $?"
done
