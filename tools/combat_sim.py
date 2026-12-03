"""Python mirror of EPoppleiOS/Combat.swift, used to sanity-check the rules without a Swift toolchain."""
import random, json, sys

def hit(enemy, st, dmg, atype, rng):
    if enemy == 'Enter':
        if rng.randrange(3) == 0 and atype != 0x30: st['hp'] -= 1
        else: st['hp'] -= dmg
    elif enemy == 'MegatronBoss':
        if rng.randrange(7) == 0: st['hp'] -= 1; return
        hp = st['hp']
        if hp > 400: st['hp'] -= dmg // 3
        elif hp > 350: st['hp'] -= dmg // 2
        elif hp > 300:
            st['hp'] -= dmg // 2
            if st['hp'] < 300 and not st['done']:
                st['done'] = True; st['hp'] -= dmg // 2
        else: st['hp'] -= dmg
    else: st['hp'] -= dmg

def kill(enemy, hp, dmg, atype=0x32, seed=1, cap=5000):
    rng = random.Random(seed); st = {'hp': hp, 'done': False}; n = 0
    while st['hp'] > 0 and n < cap:
        n += 1; hit(enemy, st, dmg, atype, rng)
    return n if st['hp'] <= 0 else None

if __name__ == '__main__':
    lv = json.load(open(sys.argv[1] if len(sys.argv) > 1 else 'docs/analysis/attack_windows.json'))['level_fields']
    for enemy, hp in (('MegatronBoss', 600), ('Enter', 200)):
        for ch in ('CPU', 'FAN'):
            row = []
            for l in ('1', '2', '3', '4', '5', 'Sp'):
                d = lv[f'Player{ch}Level{l}']['0x161']
                r = [kill(enemy, hp, d, seed=s) for s in range(1, 401)]
                ok = [x for x in r if x]
                row.append(f'{d}:{(sum(ok)/len(ok)):.0f}' if len(ok) > 200 else f'{d}:impossible')
            print(enemy, ch, row)
