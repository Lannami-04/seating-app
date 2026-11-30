interface SeatCounterProps {
  /** "Count of the day": guests still expected. Negative = that many more came than expected. Null = no count set yet. */
  remaining: number | null
  /** The number typed at the start of service (e.g. 250). */
  expected: number | null
  /** Empty chairs on regular tables right now. */
  availableRegular: number
  /** Opens the "today's count" box (to set it, or change it during service). */
  onEditCount: () => void
}

/**
 * The live seating top bar numbers: the count of the day (the big one, tap to change it)
 * and the empty chairs on regular tables.
 */
function SeatCounter({ remaining, expected, availableRegular, onEditCount }: SeatCounterProps) {
  const seatsClass = availableRegular === 0 ? 'counter__spare--short' : availableRegular <= 5 ? 'counter__spare--low' : ''
  return (
    <div className="counter" aria-live="polite">
      <div className="counter__main">
        {remaining === null ? (
          <button className="btn btn--primary counter__set" onClick={onEditCount}>
            Set today's count
          </button>
        ) : (
          <button className="counter__count" onClick={onEditCount} aria-label="Change today's count">
            {remaining < 0 ? (
              <span className="counter__spare--short">{-remaining} over</span>
            ) : (
              <>
                {remaining} <span className="counter__of">left of {expected}</span>
              </>
            )}
          </button>
        )}
        <span className="counter__seated">
          {' '}
          · <span className={seatsClass}>{availableRegular}</span> regular seats open
        </span>
      </div>
    </div>
  )
}

export default SeatCounter
