# Chess Analyzer

Records the moves of a chess game played on a real board, by watching the board through a phone camera.

## Language

**Move List**:
The moves the app has recorded for the game so far, in order.
_Avoid_: History, transcript

**Misread**:
A square whose contents the app sees wrongly in a clear view, such as a pawn seen as a bishop.
_Avoid_: Wrong piece, wrong move

**Occlusion**:
A hand, arm or other object hiding one or more squares from the camera.
_Avoid_: Blocked view, missing piece

**Desync**:
The state in which the Move List no longer leads to the position on the real board.
_Avoid_: Wrong move, illegal move

**Provisional Move**:
A move in the Move List that the app may still change as it sees more of the board.
_Avoid_: Greedy move, guess

**Confirmed Move**:
A move in the Move List that only the user can change.
_Avoid_: Final move, locked move
