package tesse

import "testing"

// Gas probes: `gno test -v -run TestGas` prints GAS per test. Per-operation
// cost = difference against TestGasSetup (see README gas table).

func TestGasSetup(t *testing.T) { newStarted() }

func TestGasApplyMove(t *testing.T) {
	m := newStarted()
	m.ApplyMove(1, 0, 2, 1, 2, 20)
}

func TestGasApplyFortify(t *testing.T) {
	m := newStarted()
	m.ApplyFortify(1, 0, 2, 20)
}

func TestGasLegalMoves(t *testing.T) {
	m := newStarted()
	m.LegalMoves()
}

func TestGasRender(t *testing.T) {
	m := newStarted()
	_ = m.RenderBoardMarkdown() + m.RenderMovesMarkdown()
}
