import fs from 'node:fs'
const p = '.github/workflows/sync-track-from-audio.yml'
let s = fs.readFileSync(p, 'utf8')
if (s.includes('compute_type:')) {
  console.log('already present - nothing to do')
  process.exit(0)
}
const inputs = [
  '      compute_type:',
  "        description: 'ctranslate2 compute type: int8 (fast) or float32 (more accurate)'",
  '        required: false',
  "        default: 'int8'",
  '      separate_vocals:',
  "        description: 'Isolate vocals with Demucs first (much better in dense passages)'",
  '        type: boolean',
  '        default: false',
  '      beam:',
  '',
].join('\n')
s = s.replace('      beam:\n', inputs)

const envLine = '      BEAM: ${{ inputs.beam }}'
s = s.replace(envLine, [
  envLine,
  '      COMPUTE_TYPE: ${{ inputs.compute_type }}',
  '      SEPARATE_VOCALS: ${{ inputs.separate_vocals }}',
].join('\n'))

const cmd = 'python transcribe_track.py --track "$TRACK_ID" --beam "$BEAM" --out-dir audio-out | tee transcribe.log'
const newCmd = 'python transcribe_track.py --track "$TRACK_ID" --beam "$BEAM" \\\n'
  + '            --compute-type "${COMPUTE_TYPE:-int8}" \\\n'
  + '            $([ "${SEPARATE_VOCALS:-false}" = "true" ] && echo --separate-vocals) \\\n'
  + '            --out-dir audio-out | tee transcribe.log'
if (!s.includes(cmd)) { console.error('transcribe command anchor not found'); process.exit(1) }
s = s.replace(cmd, newCmd)

fs.writeFileSync(p, s, 'utf8')
console.log('workflow patched')
