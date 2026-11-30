import { useState } from 'react'

interface DayCountDialogProps {
  /** The count set now, or null if none. */
  current: number | null
  /** Guests who already came today (shown so the hostess sees what the new number will mean). */
  arrived: number
  /** Save a new count, or null to clear it. */
  onSave: (count: number | null) => void
  onCancel: () => void
}

const MAX_COUNT = 10000

/** Type how many guests are expected today ("count of the day"), or change it during service. */
function DayCountDialog({ current, arrived, onSave, onCancel }: DayCountDialogProps) {
  // Kept as text so the box can be empty while typing.
  const [text, setText] = useState(current === null ? '' : String(current))
  const count = Number(text)
  const valid = text.trim() !== '' && Number.isInteger(count) && count >= 1 && count <= MAX_COUNT
  const left = count - arrived

  return (
    <div className="modal-backdrop" onClick={onCancel}>
      <form
        className="confirm"
        role="dialog"
        aria-modal="true"
        aria-labelledby="day-count-title"
        onClick={(e) => e.stopPropagation()}
        onSubmit={(e) => {
          e.preventDefault()
          if (valid) onSave(count)
        }}
      >
        <h2 id="day-count-title">Today's count</h2>
        <label className="field">
          <span className="field__label">Guests expected today</span>
          <input
            className="input input--wide"
            type="number"
            inputMode="numeric"
            min={1}
            max={MAX_COUNT}
            value={text}
            placeholder="e.g. 250"
            autoFocus
            onChange={(e) => setText(e.target.value)}
          />
        </label>
        <p className="panel__hint">
          {arrived} {arrived === 1 ? 'guest has' : 'guests have'} been seated so far today.
          {valid && (left >= 0 ? ` ${left} will be left to come.` : ` That's ${-left} over.`)}
          {text.trim() !== '' && !valid && ` Type a whole number from 1 to ${MAX_COUNT}.`}
        </p>
        <div className="confirm__actions">
          {current !== null && (
            <button type="button" className="btn btn--danger" onClick={() => onSave(null)}>
              Clear count
            </button>
          )}
          <button type="button" className="btn" onClick={onCancel}>
            Cancel
          </button>
          <button type="submit" className="btn btn--primary" disabled={!valid}>
            Save
          </button>
        </div>
      </form>
    </div>
  )
}

export default DayCountDialog
