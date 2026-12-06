# Heat gauge (ported in v4.47)

It is a fatigue mechanic: attacking heats the gauge, standing/walking cools it, and overheating after a combo makes the player A_Tired (state 0x3b, frames 0x15c+t%22 for CPU, 0x161+t%22 for FAN, duration +0x13a).

- Player fields: +0x96 = gauge (0..0x6c = 108), +0x9a = pending delta. `processHeatGauge` (CPU 0x5E870, FAN 0x6138x) moves one unit per tick from +0x9a into +0x96 (positive adds, negative subtracts, clamped to 0..108), redraws the gauge sprite (gfx 0x1d6) and, when the gauge is >= 0x32 (50), calls the virtual at +0x7b with the gauge value.
- Gains: A_Attack1/2/3 add +1 to +0x9a when a combo step connects (`[+0x12a]` flag), A_Powering adds +1 every 16 ticks while charging, `Gem` pickups and `ItemDrink` add to it (Drink: +80 for type 0xf with frame base 0x4e, -80 for type 0xe with frame base 0x2c; ctor ItemDrink(x, y, z, value, owner)).
- Use (it is the A_Tired trigger, not a power-up): at the end of the third combo step (A_Attack1 around 0x64969) the gauge selects a special attack: gauge <= 74 -> normal; 75..80 -> state 0x3b with power 0x14 (20); 81..96 -> 0x2a (42); 97..102 -> 0x40 (64); > 102 -> 0x56 (86). A_Powering (0x65597) has the same 0x4a / 0x66 thresholds.
- createItem (0x356B0) item types: 0xb/0xc/0xd -> items 0x50060/0x50260/0x50450 (energy/god/bomb family), 0xe/0xf Drink, 0x16 Bonus, 0x22, 0x24 RocketPunch, 0x23 SpeedGlove, 0x25 Roller, 0x33 something with 0x7b54.
- Cooling: A_Stand/A_Walk do `dec [+0x9a]` every 16 ticks (so the gauge falls 1 per 16 ticks while the player is not attacking).
- Port (v4.47): attack start +1, each connecting enemy +1, idle -1 per 16 ticks, one unit per tick into the gauge (0..108), tired 20/42/64/86 ticks when the gauge is > 74 at the end of a combo (> 80 -> 42, > 96 -> 64, > 102 -> 86). Shown as `HEAT n` in the HUD text. Not ported: Powering (+1 / 16 ticks), run attacks, Drink/Bonus/Gem gains (Drink spawn type -80 / +80 is not distinguishable in the spawn data), the gauge sprite, the +0x7b callback at >= 50.

## ItemDrink (v4.55)
All 6 map-placed Drinks (MAP001 ×4, MAP006 ×3, plus a MAP006 BigRock) are created with value **−80** (ctor call sites 0x2C750, 0x8C136, 0x8C500, 0x8C5CE, 0xCC1D1, 0xF9723, 0xF9752); +80 (frame 0x4E) only appears in createItem type 0xF. Frame = 0x2C + (t/3)%33. Pickup after 7 ticks adds the value to +0x9a (pending), which drains 1/tick into the gauge → port: `heatPending -= 80`.
