# 20. Decided gaps stay decided, in a file of lines as gaps prints them

## Context

A team runs `gaps` every week, or on every build. Most of its lines are decided once and stay: a row reported as a data fix stays until the fix runs, a pair of a column the tests fill at random stays chance. On the library app 21 of the lines are features and pairs; a team that has decided nine of them reads the same nine again each week to find the new ones, and a build cannot stop on `gaps`, because it exits 1 for lines nobody will act on this week.

## Decision

**`gaps --decided FILE` reads the decisions from a text file the app's repository keeps.** One gap per line, as `gaps` prints it without `rows=` and `echoes=`, then ` # ` and the reason:

```
loans feature borrowed_at <=> returned_at after # should not exist: reported as a data fix
members feature name empty # today's code must handle it: test/models/member_test.rb plants it
```

- **A line has no counts.** The counts move with every scan, and with `--counts hidden` there are none, so a line copied from one week's output still names the gap the next week. A line pasted with its counts is refused with its number, rather than read as a gap no longer there.
- **The reason is required.** A decision is read again months later, when the person who made it is not there: whether the row waits on a data fix or was set aside as chance decides whether the line may stay. The three verdicts of the skill are the usual reasons: today's code must handle it, the row should not exist, and chance.
- **Blank lines and lines that start with `#` are comments.** A gap line never starts with `#`, because it starts with a table's name.
- **A gap decided twice is refused**, with both line numbers: two reasons for one gap say two things.

**`gaps` leaves out what the file decides, and chooses the row lines again** for what is left, so a row that showed only decided lines is not printed. On the library app, with nine lines decided, 12 lines and 7 row lines are left of 21 and 11. The last line is `N decided`.

**The line of a candidate pair stands for the pairs that echo it**, as it does where `gaps` prints it with `echoes=`. Deciding it leaves out the whole group, or the next pair of the group would take its place as a new line. With `--all`, each pair is a line of its own, and is decided on its own.

**A difference line of two versions of the code can be decided**, as a gap is (`members column nickname only in TEST # production was scanned before the nickname`), so a build can pass between two scans of production. An error line and a sample line cannot: the gaps they stand for are not known.

**A line that decides no gap is `stale`**, printed as written after the gaps, and `gaps` exits 1 for it: the tests now make the row, or the data no longer holds it, and the file must shrink. A line of a table either file could not read is neither decided nor stale, because no one can say yet whether it is still a gap.

**`gaps --decided` exits 0 when nothing is left**: no gap, no difference, no stale line, and no table that could not be read. A build can run it.

**A line decides the longest gap it starts with, then ` # `.** A listed value may hold ` # `; the longest match names it whole.

**The file names features by their classes, so it holds no value the shape file may not hold**: listed values and JSON keys, and nothing else from the database. It lives where the shape file may live: in the app's repository when the owner of the data lets the shape file be committed, and beside the shape file when not.

## Rejected

- **Keeping the decisions in the shape file.** A scan writes the file again each time, and the decisions are the team's, made in the repository's history, not the copy's.
- **A YAML or JSON file.** A line as `gaps` prints it can be copied from the output and found with grep in it, and its diff reads line by line.
- **Keeping a stale line quietly.** The file would grow with every decision, and a decision whose row came back after a fix would hide it.
- **Deciding a pair alone where `gaps` prints its group.** The group's next pair would print as a new line, which says nothing new.
- **An optional reason.** A line with no reason cannot be judged again, so it can never be taken out with confidence.

## Consequences

- `test/decided_test.rb` holds the file's grammar, the longest match, and a property: a gap without a drawn set of its lines has exactly the other lines, and its row lines show each of them. `test/cli_test.rb` runs the decided file on the library app, then after a test planted the member with an empty name, where its two lines are stale.
- [0028](0028-gaps-reads-one-table-at-a-time.md) makes the features of the same rows and a common column one line, as pairs were, so a line that names an echo decides the line it echoes, and adds `TABLE *` and `TABLE.COLUMN *`, which decide a table or a column at once.
