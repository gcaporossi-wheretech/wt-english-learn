# Conversion tables

These tables belong to the rubric above. Use them exactly: they turn percentages into values on the scale, and values back into levels.

## Scale

A2 = 1.0, A2+ = 1.5, B1 = 2.0, B1+ = 2.5, B2 = 3.0, B2+ = 3.5, C1 = 4.0, C1+ = 4.5, C2 = 5.0. Round every result to the nearest half level. When a value falls exactly between two half levels, take the lower one.

## Grammar items and lexis items: percentage to value

Add up the item scores (1, 0.5 or 0) of the group and divide by the number of items in the group: grammar items are g01, g02, g03, g05, g07, g09, g10, g12 (8 items); lexis items are g04, g06, g08, g11 (4 items). Items missing from the input are not counted, and the denominator shrinks accordingly.

| Percentage of the maximum | Value | Level |
|---|---|---|
| below 30 | 1.0 | A2 |
| 30 to 41 | 1.5 | A2+ |
| 42 to 54 | 2.0 | B1 |
| 55 to 66 | 2.5 | B1+ |
| 67 to 77 | 3.0 | B2 |
| 78 to 86 | 3.5 | B2+ |
| 87 to 93 | 4.0 | C1 |
| 94 or more | 4.5 | C1+ |

The items do not discriminate C2: the highest value they can give is 4.5.

## Listening: W and O to value

W is the weighted percentage of the closed questions, between 0 and 1. The app gives you W and its level; do not recompute it. The five passages are A2, B1, B1+, B2 and B2+ (weights 1, 1, 1.25, 1.5, 1.75), so the listening table below stops at C1: the passages cannot show more. Guessing alone gives about 0.33, which is why the table starts at 0.43 for A2+.

O is the sum of the five open-question scores (0 to 2 each, so 0 to 10) divided by 10. You compute it from the scores you give in listening_open_scores. If an open answer is missing from the input, add the flag listening_closed_only and do not compute O.

| W or O | Value | Level |
|---|---|---|
| below 0.43 | 1.0 | A2 |
| 0.43 to 0.49 | 1.5 | A2+ |
| 0.50 to 0.59 | 2.0 | B1 |
| 0.60 to 0.70 | 2.5 | B1+ |
| 0.71 to 0.81 | 3.0 | B2 |
| 0.82 to 0.89 | 3.5 | B2+ |
| 0.90 or more | 4.0 | C1 |

The listening area cannot go above C1 (4.0).

Listening area value = 0.75 x value(W) + 0.25 x value(O), rounded to the nearest half level.

## Pronunciation index to level

The app computes the pronunciation index P and gives you its level and the level of the automatic fluency score, both with this table. It is listed here only so that you can read those levels.

| P | Level |
|---|---|
| below 60 | A2 |
| 60 to 64 | A2+ |
| 65 to 69 | B1 |
| 70 to 74 | B1+ |
| 75 to 79 | B2 |
| 80 to 84 | B2+ |
| 85 to 89 | C1 |
| 90 to 93 | C1+ |
| 94 or more | C2 |
