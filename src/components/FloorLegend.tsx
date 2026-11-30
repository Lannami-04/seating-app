/**
 * Key for the live floor: a regular table's color says how full it is (gray empty, yellow some guests,
 * red 1–2 seats left, green full); a dashed blue one is reserved or held for a party.
 */
function FloorLegend() {
  return (
    <div className="floor-legend">
      <span className="floor-legend__item">
        <span className="floor-legend__swatch floor-legend__swatch--free" /> Empty
      </span>
      <span className="floor-legend__item">
        <span className="floor-legend__swatch floor-legend__swatch--some" /> Some guests
      </span>
      <span className="floor-legend__item">
        <span className="floor-legend__swatch floor-legend__swatch--almost" /> 1–2 left
      </span>
      <span className="floor-legend__item">
        <span className="floor-legend__swatch floor-legend__swatch--full" /> Full
      </span>
      <span className="floor-legend__item">
        <span className="floor-legend__swatch floor-legend__swatch--reserved" /> Reserved
      </span>
    </div>
  )
}

export default FloorLegend
