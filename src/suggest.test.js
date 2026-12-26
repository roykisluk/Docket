// node --test src/
process.env.TZ = 'Asia/Jerusalem'
import { test } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { suggest } from './suggest.js'

const now = new Date(2026, 11, 16, 10, 0) // Wed 16 Dec 2026, 10:00

// The same text, letter for letter, in SuggestTests.swift.
const TABLE = `
# tasks: title | tags | category | minutes | done
+ Write intro section | paper | research | 60 |
+ Read two papers | paper reading-list | | 30 |
+ Referee report | review | | 90 |
+ Book dentist | | home | 15 |
+ Write to the bank | | home admin | 30 |
+ Résumé update | Résumé | | 30 | 5
+ Water the plants | | home | 30 | 1
+ water the plants | garden | home | 10 | 2
+ Water bill | | | 75 | 3
+ Friday report | | | 30 |
+ Swim 45m | | sport | 30 |
+ Collect 3 parcels at 9 | | | 30 |
+ לקנות חלב | קניות | בית | 30 |
+ לִקְנוֹת לֶחֶם | קניות | בית | 30 | 4
+ Tomato soup | cooking | | 30 |
# text | what is offered, as it fills the box
# tags: the most used first, then by name
x # | x #paper ; x #קניות ; x #Résumé ; x #cooking ; x #garden
# | #paper ; #קניות ; #Résumé ; #cooking ; #garden
x #p | x #paper
x #P | x #paper
x #re | x #Résumé ; x #reading-list ; x #review
x #li | x #reading-list
x #readingl | x #reading-list
x #reading-l | x #reading-list
x #ק | x #קניות
x #paper |
x #paper # | x #paper #קניות ; x #paper #Résumé ; x #paper #cooking ; x #paper #garden ; x #paper #reading-list
x #zzz |
x #pa! |
c#p |
x tmrw 9 #g | x tmrw 9 #garden
# categories; "home admin" is two words, so no cue
x @ | x @home ; x @בית ; x @research ; x @sport
x @H | x @home
x @home |
x @adm |
x @ב | x @בית
# days
x tom | x tomorrow
x TOM | x tomorrow
x ton | x tonight
x toda | x today
x wedn | x wednesday
next satu | next saturday
x to |
x tomorrow |
x fri |
x fri tom |
x in 3 days tom |
x 9:00 tom | x 9:00 tomorrow
x tomorrow morn |
x tonic |
# earlier tasks: open ones, then the last done; one of each; never one that reads as a cue
wri | Write intro section 1h #paper @research
write | Write intro section 1h #paper @research
write  i | Write intro section 1h #paper @research
wr |
intro |
write intro section | Write intro section 1h #paper @research
Write intro section 1h #paper @research |
wat | Water bill 75m ; water the plants 10m #garden @home
water t | water the plants 10m #garden @home
water  |  Water bill 75m ; water the plants 10m #garden @home
resu | Résumé update #Résumé
fri |
swi |
col |
write #paper |
לקנ | לקנות חלב #קניות @בית ; לִקְנוֹת לֶחֶם #קניות @בית
tom | tomorrow ; Tomato soup #cooking
`
const cells = (l) => l.split('|').map((s) => s.trim())
const lines = TABLE.trim().split('\n').filter((l) => !/^# (?!\|)/.test(l))
const tasks = lines.filter((l) => l[0] === '+').map((l, i) => {
  const [title, tags, category, minutes, done] = cells(l.slice(1))
  return { id: String.fromCharCode(97 + i), title, tags: tags ? tags.split(' ') : [], category: category || null, minutes: +minutes, pos: i, done_at: done ? +done : null }
})

test('the table', () => {
  for (const line of lines.filter((l) => l[0] !== '+')) {
    const text = line.slice(0, line.indexOf('|') - 1), want = cells(line)[1]
    assert.equal(suggest(text, tasks, now).map((s) => s.text.trim()).join(' ; '), want, line)
  }
  const swift = readFileSync(new URL('../app/DocketCore/Tests/DocketCoreTests/SuggestTests.swift', import.meta.url), 'utf8')
  assert.ok(swift.includes(TABLE), 'the Swift tests hold another table')
})

test('a picked cue ends in a space, a picked task does not', () => {
  assert.deepEqual(suggest('x #pap', tasks, now), [{ label: '#paper', text: 'x #paper ' }])
  assert.deepEqual(suggest('x frid', tasks, now), [{ label: 'friday', text: 'x friday ' }])
  assert.equal(suggest('book', tasks, now)[0].text, 'Book dentist 15m @home')
})
