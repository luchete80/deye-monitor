# Deye Monitor — Delivery 3

Monitor web liviano para el inversor esperado **Deye SUN-6K-OG03LP1-EU-AM2** (monofásico, familia SG03LP1). Consume MQTT publicado por otro servicio; no se conecta a Modbus ni modifica, copia o incluye `deye-inverter-mqtt` ni `deye-dashboard`.

Además del estado en memoria, esta entrega mantiene un historial SQLite local y
un plot uPlot empaquetado en el proyecto; no depende de una CDN. La interfaz usa
un área configurable, con cuatro bloques 2×2 y un plot inferior.
No incluye Docker, WebSocket ni comandos MQTT.

## Ejecutar deye-inverter-mqtt en WSL

`deye-inverter-mqtt` no está clonado como repositorio local: se ejecuta desde
la imagen Docker `ghcr.io/kbialek/deye-inverter-mqtt`. Su configuración está en
`/home/luciano/deye-test/config.env`.

Para ejecutarlo en primer plano y ver su salida directamente:

```bash
cd ~/deye-test
sudo docker run --rm \
  --network host \
  --log-driver json-file \
  --log-opt max-size=10m \
  --log-opt max-file=3 \
  --env-file config.env \
  ghcr.io/kbialek/deye-inverter-mqtt
```

Se detiene con `Ctrl+C`. Si ya existe el contenedor persistente `deye-mqtt`, se
puede iniciar y seguir sus logs con:

```bash
sudo docker start deye-mqtt
sudo docker logs -f deye-mqtt
```

Para comprobar si el contenedor existe y consultar su estado:

```bash
sudo docker ps -a --filter name=deye-mqtt
```

## Ejecución local

```bash
python3 -m venv .venv
. .venv/bin/activate
pip install -r requirements.txt -r requirements-dev.txt
cp .env.example .env
# editar .env: DEYE_DATA_SOURCE=simulated
python -m deye_monitor
```

Abrir `http://127.0.0.1:5000`. El modo `simulated` reproduce el fixture elegido por `DEYE_FIXTURE`, en un hilo distinto del cliente MQTT. El modo `mqtt` usa paho-mqtt y reconecta con `connect_async`/`loop_start`; sus callbacks sólo adaptan el mensaje y actualizan el estado protegido por lock.

Para pruebas: `pytest`.

## Acceso al dashboard desde la LAN después de reiniciar

Conservá `DEYE_HOST=127.0.0.1` y `DEYE_PORT=5000` en el `.env` de la
Raspberry. Si Mosquitto corre en la Pi, conservá también
`DEYE_MQTT_HOST=localhost`. Seguí arrancando el monitor con el método que ya
usás. El reenvío de abajo inicia con systemd y pasa las solicitudes de la IP
Wi-Fi al dashboard local.

Reservá la IP de la Raspberry en el DHCP del router para mantener la misma
dirección después de reiniciar. En el bloque siguiente se usa
`192.168.1.46`. Reemplazala si tu Raspberry tiene otra IP.

Ejecutá este bloque **una sola vez en la terminal de la Raspberry**:

```sh
sudo sh <<'EOF'
set -eu
proxy=/usr/lib/systemd/systemd-socket-proxyd
test -x "$proxy" || proxy=/lib/systemd/systemd-socket-proxyd
test -x "$proxy"

cat > /etc/systemd/system/deye-lan-forward.socket <<'UNIT'
[Unit]
Description=Deye Monitor LAN listener

[Socket]
ListenStream=192.168.1.46:5000
FreeBind=yes

[Install]
WantedBy=sockets.target
UNIT

cat > /etc/systemd/system/deye-lan-forward.service <<UNIT
[Unit]
Description=Forward LAN requests to Deye Monitor

[Service]
ExecStart=$proxy 127.0.0.1:5000
UNIT

systemctl daemon-reload
if systemctl is-active --quiet deye-monitor-lan.socket; then
    systemctl stop deye-monitor-lan.socket deye-monitor-lan.service
fi
systemctl enable deye-lan-forward.socket
systemctl restart deye-lan-forward.socket
systemctl is-enabled deye-lan-forward.socket
systemctl is-active deye-lan-forward.socket
EOF
```

La salida debe incluir `enabled` y `active`. Desde un celular o una
computadora conectados a la misma LAN, abrí `http://192.168.1.46:5000`.
Para verificar el reenvío y la telemetría, abrí
`http://192.168.1.46:5000/health`. Con lecturas actualizadas debería devolver
`"broker":"connected"` y `"stale":false`. Los equipos que alcancen el puerto
también podrán usar los controles del dashboard.

## Ejecución persistente en Raspberry Pi

`deye-monitor.service.example` muestra cómo ejecutar el monitor como servicio
systemd y volver a iniciarlo si el proceso termina por error. Antes de instalarlo,
ajustar `User`, `WorkingDirectory`, `EnvironmentFile` y `ExecStart` a la cuenta,
la ubicación del checkout y el entorno virtual de cada Raspberry. Luego copiarlo
a `/etc/systemd/system/deye-monitor.service`, ejecutar
`sudo systemctl daemon-reload`, `sudo systemctl enable --now deye-monitor` y
consultar errores de arranque y fallbacks de `stderr` con
`sudo journalctl -u deye-monitor`. Los mensajes Python normales se guardan en
`DEYE_LOG_PATH` (por defecto `data/deye-monitor.log`).

La plantilla no se instaló ni se activó en ninguna Raspberry. Si se adopta,
evitar iniciar una segunda copia: quitar de `inicia.sh` la línea
`python -m deye_monitor &` o dejar de ejecutar ese script para arrancar el
monitor. Mantener ambos lanzadores puede provocar que uno choque con el puerto
5000 mientras systemd intenta reiniciarlo.

`Restart=on-failure` recupera un proceso que termina; no detecta un proceso
bloqueado ni reinicia la Raspberry. Para diagnosticar un bloqueo completo hay
que comprobar por separado el estado del sistema, espacio libre, memoria y
temperatura de la Raspberry. Tras recuperar acceso, revisar:

```sh
free -h
df -h
sudo journalctl -b -1 -k --no-pager | tail -n 200
sudo journalctl -u deye-monitor -b -1 --no-pager
vcgencmd get_throttled
vcgencmd measure_temp
```

`journalctl -b -1` consulta el arranque anterior cuando journald conserva esos
registros. `get_throttled` ayuda a detectar subtensión y limitación térmica; la
temperatura muestra el estado actual. La aplicación escribe sus mensajes Python
en `data/deye-monitor.log`, con rotación de 10 MiB y hasta tres respaldos
(hasta unos 40 MiB en total). `DEYE_LOG_PATH` en el entorno o `.env` permite
elegir otra ubicación; las rutas relativas parten del directorio de trabajo y
el usuario del servicio debe poder escribirlas. Si el archivo no se puede
abrir, los mensajes van a `stderr` y quedan en el journal.

El contenedor `deye-mqtt` creado por `configura.sh` limita sus logs JSON de Docker
a 10 MiB por archivo y tres archivos. Estas opciones se aplican al crear un
contenedor nuevo. `configura.sh` detiene y elimina el contenedor existente antes
de crearlo, así que ejecutar el script causa una interrupción breve; revisar la
ruta externa de `config.env` antes de hacerlo. No se requiere tocar los datos de
configuración para que Docker rote sus logs.

## API

- `GET /health`: proceso vivo, estado del broker y frescura.
- `GET /api/state`: snapshot normalizado; campos no recibidos son `null`.
- `GET /api/history?range=1h|6h|12h|24h`: muestras históricas completas, en
  orden cronológico y nunca anteriores a la ventana conservada.
- `GET /events`: stream Server-Sent Events con evento `state`. La página carga primero la API y después escucha SSE; el navegador reconecta de forma nativa.

El snapshot incluye timestamps y frescura por campo (`field_timestamps`,
`field_freshness`), `observed_at`, y estados separados de broker, servicio MQTT,
logger y dato stale. `stale` global se calcula con los campos obligatorios de
`DEYE_FRESH_REQUIRED_FIELDS`; nunca convierte un valor ausente en cero. El total
solar permanece `null` hasta recibir PV1 y PV2.

`observed_at` es el último evento (incluye conectividad), mientras
`data_observed_at` es la última métrica. La página muestra la antigüedad relativa
de esta última, para que una reconexión no parezca una lectura nueva.

## Historial

Cada `DEYE_HISTORY_INTERVAL_SECONDS` (5 por defecto) se toma una copia del
estado actual en una transacción SQLite. Se almacena sólo si PV total, carga,
potencia de batería, potencia de red y SOC existen y siguen frescos; un estado
parcial no se convierte en ceros ni se registra como una muestra válida. La base
se versiona con `PRAGMA user_version` y se guarda en `DEYE_HISTORY_DB_PATH`
(`data/deye-monitor.sqlite3` por defecto).

La limpieza corre con cada ciclo y conserva únicamente las últimas
`DEYE_HISTORY_RETENTION_HOURS` (24 por defecto). Por eso un reinicio conserva
las muestras dentro de esa ventana y una consulta de 24 h no puede exponer datos
expirados. Cuando falta una muestra, los gráficos reciben un hueco (`null`), no
una lectura de 0 W.

## Interfaz y plot

### Tamaño de pantalla

El tamaño y la fuente del tablero se configuran en
`deye_monitor/static/config.css`:

```css
:root{
  --dashboard-width:1024px;
  --dashboard-height:600px;
  --dashboard-font-size:12px;
  --dashboard-gauges-width:50%;
}
```

Los valores predeterminados corresponden a una pantalla de 1024×600. El tamaño
efectivo nunca supera el espacio disponible, por lo que también se adapta a
pantallas más chicas. Para achicar o agrandar todos los textos, cambiar
`--dashboard-font-size`. Después de modificarlo, recargar el navegador con
`Ctrl+F5` si todavía muestra el CSS anterior.

`--dashboard-gauges-width` limita sólo el bloque de los cuatro relojes. Con
`50%` ocupa como máximo la mitad del ancho real del tablero (512 px cuando el
tablero mide 1024 px); el gráfico inferior sigue usando todo el ancho.

En la pantalla se muestran Paneles arriba a la
izquierda (verde), Grid arriba a la derecha (violeta), Batería abajo a la
izquierda (celeste) y UPS / Casa abajo a la derecha (amarillo). No se muestra un
bloque central del inversor. El conjunto 2×2 conserva una proporción cuadrada y
se centra dentro del ancho configurado para que las tarjetas no se ensanchen y las
flechas mantengan su posición relativa. El plot sí usa todo el ancho disponible.
En móvil la columna pasa a ocupar todo el ancho.

Los gráficos consultan el historial cada 30 segundos y el resumen de energía
mantiene su actualización independiente cada 5 segundos. “Generación solar” se
abre por el botón “Gráfico solar” en una página aparte, con su propio historial
de PV y enlace para volver al tablero.

El plot consulta el historial de 24 horas, pero su eje de tiempo queda fijo al
día calendario local actual, desde las 0 hasta las 24 h, con marcas horarias
fijas. Generación,
Consumo de Grid y Consumo total usan el eje izquierdo en W. El porcentaje de
carga de batería usa el eje derecho, con escala fija de 0 a 100 %. Los valores
cero no se dibujan: se muestran como huecos para evitar los pulsos transitorios
del logger. Un valor ausente también sigue siendo un hueco (`null`). Las lecturas transitorias en las que
todas las potencias y el SOC llegan simultáneamente en cero se consideran
inválidas y se dibujan como un hueco; los ceros individuales legítimos se
conservan.

La serie amarilla de consumo requiere un valor estrictamente mayor que cero;
los ceros y valores negativos inválidos se omiten. El gráfico no inventa datos
anteriores al inicio del historial: si el servicio comenzó al mediodía, la mitad
izquierda del día queda vacía.

La frescura se evalúa por bloque y se muestra como “Actualizado”, “Dato antiguo”,
“Sin conexión” o “Sin dato”.

### Escenarios visuales reproducibles

Los fixtures siguientes son datos sintéticos de interfaz, no evidencia del
inversor real. Con el entorno virtual activo, elegí uno de
`pv_load`, `grid_import`, `grid_export`, `battery_charge`,
`battery_discharge`, `deadband` u `offline` y ejecutá:

```bash
export SCENARIO=pv_load
DEYE_DATA_SOURCE=simulated \
DEYE_FIXTURE="fixtures/flow/${SCENARIO}.json" \
DEYE_TOPIC_GRID_POWER=ac/grid_power \
DEYE_GRID_POWER_SIGN=import_positive \
DEYE_TOPIC_BATTERY_POWER=battery/power \
DEYE_BATTERY_POWER_SIGN=charge_positive \
DEYE_TOPIC_UPS_LOAD_POWER=ac/ups/total_power \
python -m deye_monitor
```

Abrí `http://127.0.0.1:5000`. El modo simulado se identifica como tal. Para el
fixture stale, ejecutá explícitamente antes del comando anterior:

```bash
export SCENARIO=stale
export DEYE_STALE_AFTER_SECONDS=-1
```

Los bloques y el encabezado mostrarán el estado “Dato antiguo”.

## Configuración y validación pendiente (Delivery 0)

Copiar `.env.example` a `.env`. Todos los suffixes, prefijo, umbral stale y credenciales MQTT son configurables allí. El adaptador inicial cubre `dc/pv1/power`, `dc/pv2/power`, `day_energy`, `ac/l1/voltage`, `ac/daily_energy_bought`, `ac/daily_energy_sold`, `ac/total_power`, `radiator_temp` y `ac/temperature`. El total diario de PV usa `DEYE_TOPIC_PV_ENERGY_TODAY` (`day_energy` por defecto); queda separado del historial PV integrado desde potencia anterior al cambio.

No se infieren SOC, potencia/estado de batería, consumo UPS + Load ni potencia de red. `ac/total_power` queda como diagnóstico del inversor, no como carga ni red. Sólo se puede habilitar potencia de red/batería con sus variables de topic y una convención explícita (`import_positive`/`export_positive`, `charge_positive`/`discharge_positive`); con `unknown` no se publica un valor. El topic de salida se habilita por separado con `DEYE_TOPIC_UPS_LOAD_POWER`, una vez confirmado en Delivery 0.

Las convenciones de signo son estrictas: un valor distinto de esos conjuntos
detiene el arranque con un error de configuración, en lugar de interpretar una
potencia ambiguamente. Los valores publicados se normalizan a importación de
red positiva y descarga de batería positiva; la carga de batería queda negativa.

Antes de conectar al inversor real se debe validar y documentar: existencia y unidades de cada topic, prefijo y nivel de logger, payload/retained, frecuencia real y umbral stale, significado de `status` y `logger_status`, y signos de potencia de red/batería durante importación, exportación, carga y descarga. Los fixtures `grid_*_hypothesis.json` son hipótesis de signo, no evidencia.

## Fixtures

`fixtures/` contiene estados iniciales, producción PV, importación/exportación
hipotéticas, mensajes fragmentados, logger offline y datos stale. Para ejecutar
los fixtures de red hay que configurar explícitamente
`DEYE_TOPIC_GRID_POWER=ac/grid_power_unvalidated` y una convención de signo;
esa configuración sigue siendo una hipótesis sintética. Son entradas de
desarrollo y tests, no una captura física de Delivery 0.

### Tablero y acumulados de energía (plan Luna)

Los máximos de Sol, Red, Batería y Casa se configuran en `.env` con
`DEYE_GAUGE_SOLAR_MAX_W`, `DEYE_GAUGE_GRID_MAX_W`,
`DEYE_GAUGE_BATTERY_MAX_W` y `DEYE_GAUGE_LOAD_MAX_W`.
Si el máximo solar queda vacío, usa `DEYE_SOLAR_CAPACITY_W` (valor inicial
6000 W, ajustar a la instalación real). Reiniciar el servicio después de editar.
El centro de Casa sigue mostrando potencia; la barra del consumo diario usa
6 kWh, luego 12 kWh y después múltiplos de 6, configurables en `.env`.

Configurar `DEYE_BATTERY_USABLE_KWH` con la capacidad útil **entre** los límites
`DEYE_BATTERY_SOC_MIN_PCT=25` y `DEYE_BATTERY_SOC_MAX_PCT=95`. Sin capacidad
configurada no se calcula energía ni tiempo restante. Los kWh disponibles se
calculan proporcionalmente al SOC entre esos límites; la duración es estimada
con potencia suavizada y no supone pérdidas/rendimientos desconocidos.
La alerta inferior aparece con SOC ≤ mínimo si no carga, y la superior con
SOC ≥ máximo si carga. Requieren SOC y potencia frescos y conectividad válida.
`DEYE_ALERT_BEEP_ENABLED=true` ofrece un botón para activar/silenciar el sonido
por sesión; nunca suena hasta que el usuario lo habilita.

`DEYE_BILLING_DAY` debe contener el día real de facturación (1–31). Si queda
vacío, Red pide configurarlo. En meses cortos se usa el último día del mes.
Red acumula importaciones, separadas de exportaciones. `DEYE_TIMEZONE` define
los días, meses y ciclos; inicialmente `America/Argentina/Buenos_Aires`.
`DEYE_GRID_ABSENT_BELOW_V=10` considera ausencia de tensión sólo cuando la
lectura de tensión es fresca. Lecturas desconocidas/vencidas no indican corte.

SQLite guarda agregados diarios en `energy_days` y bases del contador mensual
reiniciable en `energy_resets`, independientemente de la retención del historial.
Casa y Red se integran por separado. La integración de Casa solo requiere su
potencia. El total solar diario guarda el último contador MQTT del día local.
Para Casa y Red, se integra la parte positiva de potencia con intervalos cortos y frescos,
separando días locales y cruces por cero. Los contadores diarios de compra/venta
del equipo corrigen la estimación entre lecturas válidas, con control de saltos
imposibles y reinicios. No se integra a través de huecos de datos o reinicios del
monitor. Los períodos con cobertura insuficiente aparecen como `parcial`.
La cobertura es del muestreo observado, no una garantía de precisión del equipo.

Casa muestra hoy, mes calendario actual y mes calendario anterior cerrado.
El botón de reset reinicia un contador separado del total calendario; no borra
historial ni altera el total de Red. La base y fecha del reset sobreviven al
reinicio y el contador comienza un nuevo mes automáticamente.
No se reconstruyen meses pasados a partir de las 24 horas de datos existentes.
Los períodos aún sin mediciones aparecen como “Sin historial suficiente”.

API agregada:

- `GET /api/dashboard-config`: configuración pública sin credenciales.
- `GET /api/energy`: acumulados, límites de períodos y cobertura.
- `POST /api/energy/home/reset` con cuerpo JSON `{}`: reinicia el contador mensual de Casa.

Los plots usan `[ahora - 24 h, ahora]`, con horas y fechas locales. No cargan
datos demo automáticamente ante ausencia de datos reales. Los huecos de
medición se muestran como cortes y no se dibujan muestras futuras.
