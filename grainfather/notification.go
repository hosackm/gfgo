package grainfather

import (
	"fmt"
)

type Notification interface {
	Scan(s string)
	Update(d *Device)
}

type ThermometerNotification struct {
	target  float64
	current float64
}

func (t *ThermometerNotification) Scan(s string) {
	fmt.Sscanf(s, "X%f,%f", &t.target, &t.current)
}

func (t *ThermometerNotification) Update(d *Device) {
	d.CurrentTemp = t.current
	d.TargetTemp = t.target
}

type TimerNotification struct {
	active        int
	totalMins     int
	minsRemaining int
	secsRemaining int
}

func (t *TimerNotification) Scan(s string) {
	fmt.Sscanf(s, "T%d,%d,%d,%d", &t.active, &t.minsRemaining, &t.totalMins, &t.secsRemaining)
}

func (t *TimerNotification) Update(d *Device) {
	d.TimerActive = t.active == 1
	d.MinutesLeft = t.minsRemaining
	d.SecondsLeft = t.secsRemaining
	d.TimerTotal = t.totalMins
}

type StageNotification struct {
	heat    int
	pump    int
	auto    int
	ramp    int
	inter   int
	code    int
	stage   int
	delayed int
}

func (sn *StageNotification) Scan(s string) {
	fmt.Sscanf(s, "Y%d,%d,%d,%d,%d,%d,%d,%d", &sn.heat, &sn.pump, &sn.auto, &sn.ramp, &sn.inter, &sn.code, &sn.stage, &sn.delayed)
}

func (s *StageNotification) Update(d *Device) {
	d.StageNumber = s.stage
	d.InteractionCode = s.code

	d.HeatOn = s.heat == 1
	d.PumpOn = s.pump == 1
	d.AutoMode = s.auto == 1
	d.RampActive = s.ramp == 1
	d.InteractionMode = s.inter == 1
	d.DelayedHeatMode = s.delayed == 1
}

type MashNotification struct {
	power       int
	paused      int
	step        int
	interrupted int
	manual      int
	sparge      int
}

func (m *MashNotification) Scan(s string) {
	fmt.Sscanf(s, "W%d,%d,%d,%d,%d,%d", &m.power, &m.paused, &m.step, &m.interrupted, &m.manual, &m.sparge)
}

func (m *MashNotification) Update(d *Device) {
	d.PowerPercent = m.power
	d.TimerPaused = m.paused == 1
	d.StepMashMode = m.step == 1
	d.RecipeInterrupted = m.interrupted == 1
	d.ManualPowerMode = m.manual == 1
	d.SpargeAlertDisplayed = m.sparge == 1
}

type BoilNotification struct {
	temp float64
}

func (b *BoilNotification) Scan(s string) {
	fmt.Sscanf(s, "C%f", &b.temp)
}

func (b *BoilNotification) Update(d *Device) {
	d.BoilTemp = b.temp
}
