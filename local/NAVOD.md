# Trénink vlastního bota na tvém notebooku (Linux Mint)

Všechno běží jen na tvém počítači, zdarma. Trénuje se na procesoru, takže je to pomalé: první
použitelný bot (porazí náhodného hráče) bude za pár minut, rozumně hrající za několik dní a silný
spíš za měsíce. Trénink můžeš kdykoli zastavit a později na něj navázat.

## Poprvé

1. Otevři **Terminál** (menu → Terminál, nebo `Ctrl+Alt+T`).
2. Vlož tenhle řádek (v terminálu se vkládá `Ctrl+Shift+V`) a stiskni Enter:

   ```
   curl -sL https://raw.githubusercontent.com/FrogFromHeII/DeepStruggle/kaggle-training/local/trenink.sh -o ~/trenink.sh && bash ~/trenink.sh
   ```

3. Skript se zeptá na **heslo k počítači** (to, kterým se přihlašuješ). Při psaní se nezobrazuje,
   to je v pořádku. Potřebuje ho jen k instalaci překladače.
4. Pak si stáhne a nainstaluje, co potřebuje (asi 1-2 GB), a sestaví herní engine. Poprvé to trvá
   zhruba 15-30 minut. Potom začne trénink a v terminálu poběží řádky jako:

   ```
   [2,048,000/4,000,000,000 steps ...] It 250 | Steps: 2,048,000 (1,500 st/s) | ...
   ```

   `st/s` je počet kroků tréninku za sekundu.

## Zastavení

V okně terminálu stiskni **Ctrl+C**. Skript trénink zastaví a uloží aktuálního bota na plochu jako
**`bot_latest.onnx`**. Pak můžeš terminál zavřít nebo vypnout počítač.

## Pokračování

Otevři terminál a napiš:

```
bash ~/trenink.sh
```

Trénink naváže tam, kde skončil (nanejvýš ztratí posledních pár minut).

## Automaticky, když nejsi u počítače

Trénink se může spouštět sám: když 5 minut nesáhneš na myš ani klávesnici (a notebook je na
nabíječce), začne trénovat. Jakmile se vrátíš a pohneš myší, trénink se zastaví, uloží a na plochu
dá nejnovějšího bota. Při trénování i zastavení se ukáže krátké upozornění.

**Zapnutí** (jednou, předtím musí aspoň jednou proběhnout ruční `bash ~/trenink.sh`). Zastav ruční
trénink (Ctrl+C) a do terminálu vlož:

```
curl -sL https://raw.githubusercontent.com/FrogFromHeII/DeepStruggle/kaggle-training/local/automat.sh -o ~/automat.sh && bash ~/automat.sh zapnout
```

Zeptá se na heslo (doinstaluje malý nástroj `xprintidle`). Od té chvíle hlídač běží a spustí se sám
i po každém přihlášení.

**Jak to běží:** `bash ~/automat.sh stav`

**Vypnutí:** `bash ~/automat.sh vypnout` (běžící trénink se uloží)

Jinou dobu nečinnosti nastavíš při zapnutí, třeba 15 minut: `IDLE_MIN=15 bash ~/automat.sh zapnout`.
Záznam tréninku je v `~/DeepStruggle/trenink.log`.

## Hraní proti botovi

1. Otevři [mihaild.github.io/DeepStruggle](https://mihaild.github.io/DeepStruggle/).
2. Přetáhni na stránku soubor `bot_latest.onnx` z plochy.
3. Zvol, za koho hraješ (US nebo SSSR), a hraj.

Novějšího bota dostaneš kdykoli: zastav trénink (Ctrl+C), nebo v jiném terminálu spusť
`bash ~/trenink.sh export`, které uloží bota na plochu bez zastavení tréninku.

## Dobré vědět

- Trénink vytíží procesor, notebook se zahřeje a větráček bude slyšet. Běží s nižší prioritou, takže
  prohlížeč a běžná práce by měly jít dál. Notebook nech zapojený v zásuvce.
- Pokud chceš počítač méně vytížit, spusť trénink třeba s polovinou vláken:
  `THREADS=4 bash ~/trenink.sh`
- Vše je ve složce `~/DeepStruggle`. Uložený trénink je v `~/DeepStruggle/data/checkpoints`.
  Tu složku nemaž, jinak začne trénink od nuly.

## Když něco selže

Zkopíruj posledních asi 30 řádků z terminálu a pošli mi je.
