# Zeron × Pi: perfiles y subagentes

Fecha: 2026-12-11
Repositorio: análisis separado de `zeronsh/zeron`; no se toca la instalación.
Documento de trabajo: `odd/tasks/pi-profiles-and-subagents.md`.

## 1. Resumen ejecutivo

**Sí se puede construir, pero no todo como un plugin sandboxed.**

La solicitud tiene dos mitades con costes muy distintos:

1. **Perfiles de Pi en el selector de modelo.** Un plugin puede *leer* los perfiles, *mostrarlos* y *cambiar el modelo del chat* (`models.set`). Pero **no puede añadir una pestaña dentro del selector nativo** ni **aplicar un perfil a la sesión de Pi que ya está corriendo**. Eso último solo se consigue hablando con el proceso `pi` que Zeron posee, y un plugin no tiene acceso a su stdin/stdout.
2. **Subagentes de Pi en ejecución.** Un plugin puede mostrar un panel con los subagentes leyendo los ficheros de historial de `gentle-pi`, pero esos ficheros solo se escriben al lanzar y al terminar: no hay progreso en vivo. Para verlos en vivo (estado, paso, herramienta activa, cancelar) hace falta el canal Desktop RPC de `gentle-pi`, que también vive dentro del proceso `pi`.

**Recomendación:** un puente pequeño en el harness de Pi de Zeron (o un fork/PR) que active el host interactivo y hable el Desktop RPC de `gentle-pi`; después, dos plugins (o UI nativa para el selector) consumiendo esos datos. Es la única ruta que cumple S3 (pestaña en el selector + modelos que cambian) y S4 (subagentes en vivo) sin mentir sobre lo que se ve.

Si no se quiere tocar el core, hay un **MVP de plugins puros** que entrega una parte útil: lista/edición de perfiles, cambio del modelo del chat, pin de perfil para chats nuevos y un panel de subagentes con granularidad de lanzamiento/fin. Está descrito como opción A.

## 2. Qué existe hoy (evidencia)

### 2.1 Plugins de Zeron

Un plugin es una carpeta con `zeron-plugin.json`, `init.luau` y `zeron.luau`, firmada con Ed25519 y ejecutada en un sandbox con permisos declarados (`apps/zgx/docs/plugins.md:5-71`). Lo relevante para este proyecto:

- **UI:** `zeron.place` con selectores estables, `panel.tabs`, `pages.add`, `ui.command`. Los selectores estables están en `apps/zgx/src/plugins/elements.rs:14-68`; **el selector de modelo no está en esa lista**.
- **Datos de agentes:** `zeron.models(harness)`, `zeron.chat_model(chat)`, `zeron.set_model`, `zeron.set_default_model`, `zeron.accounts`, `zeron.usage` (`apps/zgx/docs/plugins.md:442-467`). El catálogo del harness usa `provider/modelId`, los mismos ids que guardan los perfiles de `gentle-pi` (`crates/harness/src/pi/catalog.rs:16-55`); la UI puede anteponer el harness (`pi/…`), algo a confirmar en el spike.
- **Procesos:** `commands` permite ejecutar programas nombrados en el manifiesto, sin shell, y devuelve `{status, stdout, stderr}` (`apps/zgx/docs/plugins.md:324-360`; `apps/zgx/plugins-sdk/zeron.luau:485`). Es la única vía práctica para leer o escribir ficheros ajenos.
- **Servicio headless:** `service.luau` con `zeron.watch`, `zeron.run`, `zeron.emit` (`apps/zgx/docs/plugins.md:362-441`). Sirve para vigilar la carpeta de tareas de Pi y avisar a la ventana.
- **Lo que no hay:** no hay API para leer el contenido de un fichero, ni para escribirlo, ni para hablar con el proceso de un harness. `files.read` solo da rutas y nombres (`apps/zgx/docs/plugins.md:49`). El selector de modelo es un `Dropdown` privado dentro del composer, sin id estable; `ui.change` solo cubre objetivos declarados (`apps/zgx/src/plugins/grants.rs:141-149`). `ui.replace` sustituye pantallas completas (`apps/zgx/docs/plugins.md:20-22`), no un componente interno del picker.

Consecuencia directa: **no hay un punto de extensión estable para una pestaña dentro del selector nativo**. Un plugin podría intentar colgarse de un id interno (`#model-picker-account`) cuando el popover está abierto, pero no puede integrarse con las pestañas del picker ni filtrar la lista de modelos; eso sigue requiriendo UI nativa, o reemplazar toda la pantalla de chat (frágil y de alto mantenimiento). Un chip junto al composer (`#composer-toolbar` es estable) o una página/tab del panel sí son posibles.

### 2.2 El harness de Pi en Zeron

Zeron lanza `pi --mode rpc --no-themes`, con `PI_CODING_AGENT_DIR` y el entorno de credenciales (`crates/harness/src/pi/mod.rs:152-166`). **No pone `GENTLE_SHELL_INTERACTIVE_HOST`.** `PI_EXECUTABLE` permite apuntar a otro binario, pero se lee del entorno del proceso de Zeron (`crates/harness/src/pi/mod.rs:86-108`), no de un plugin.

Los frames `extension_ui_request` que no son diálogos (`select`, `confirm`, `input`, `editor`) se descartan en `crates/harness/src/pi/ui.rs:15-20`. Esto incluye `setWidget`, el canal por el que `gentle-pi` publica el estado vivo de los subagentes. Por eso no se ven.

Zeron tiene su propia delegación (`docs/delegation.md`): los “Subagents” que muestra son chats hijos creados por Zeron, no los subagentes internos de Pi. Son dos mundos distintos.

### 2.3 `gentle-pi`: perfiles y estado

Los perfiles del usuario están en `~/.pi/gentle-ai/profiles.json`:

```json
{
  "kind": "gentle-pi.agent_model_profiles",
  "version": 1,
  "profiles": {
    "claude-balanced": { "orchestrator": { "model": "...", "thinking": "..." }, "rol": { "...": "..." } },
    "aperture-deepseek": { "...": "..." },
    "mixed": { "...": "..." }
  },
  "active": "mixed",
  "workflow": { "mixed": { "orchestratorMode": "full-delegation" } }
}
```

Cada perfil tiene un `orchestrator` (modelo/thinking del chat principal) y un mapa de roles (`gentle-ai-worker`, `gentle-ai-verify`, `review-*`, `jd-*`, …). La ruta soportada para aplicar un perfil a una sesión viva es el **Desktop RPC** de `gentle-pi`:

- `get_snapshot { sections: ["profiles", ...] }` → perfiles, modelo, agentes, actividad.
- `apply_profile { profile, mode: "session" }` → “Use in this session”, sin escribir routing global.
- `set_config { store: "profiles", ... }` → editar un perfil con revisión y normalización.
- `list_subagents`, `cancel_subagent`, `get_subagent_thread` → subagentes vivos, cancelación e hilo.

Evidencia: `~/.pi/agent/npm/node_modules/gentle-pi/docs/desktop-rpc.md:10-43` (activación y transporte), `:74` (`get_snapshot`), `:860` (`list_subagents`), `:914` (`cancel_subagent`), `:946` (`get_subagent_thread`), `:1046` (`apply_profile`). El transporte es un `prompt` normal de Pi con `/gentle:desktop {json}` y la respuesta llega como `extension_ui_request` con `widgetKey: "gentle-desktop-rpc"`. Es exactamente el canal que Zeron ya posee, pero no lo usa.

La activación exige `GENTLE_SHELL_INTERACTIVE_HOST=1` en el proceso `pi` (`lib/rpc-host.ts:8-16`), y el host se considera interactivo solo en `--mode rpc`. Zeron no lo pone. **Un plugin no puede ponerlo en un proceso que ya está corriendo.**

La sesión del usuario ya está usando perfiles dentro de Zeron: el JSONL de la sesión `01a26688-…` contiene `{"kind":"bind","origin":"global","name":"mixed","modelProfiles":{"orchestrator":{"model":"claude-bridge/claude-sonnet-5-5"}...}}`. Es decir, el problema no es que Pi no aplique perfiles; es que Zeron no los muestra ni permite cambiarlos.

### 2.4 Subagentes de Pi: qué se escribe y cuándo

`gentle-pi` guarda un fichero por tarea en `~/.pi/agent/gentle-agents/tasks/<id>.json`, con:

- `id`, `agent`, `status` (`queued`, `running`, `waiting`, `completed`, `failed`, `cancelled`, `timed_out`), `model`, `modelSource`, `thinking`, `cwd`, `parentSessionId`, `sessionPath`, `turns`, `toolCalls`, `usage`, `createdAt`, `startedAt`, `endedAt`.

Se escribe **al lanzar** y **al terminar** (`lib/agents-history.ts:48-70`; `extensions/gentle-agents.ts:1191-1205`). No hay actualización por paso. Aun así, un subagente `running` aparece como tal desde el lanzamiento, y se puede complementar con `tail` del JSONL hijo (`sessionPath`) para ver actividad reciente.

Esto es clave: **los ficheros de tareas sí se escriben en sesiones lanzadas por Zeron**. Hoy hay dos tareas de `gentle-ai-worker` cuyo `parentSessionId` (`01a26688-…`) coincide con una sesión de Zeron mapeada en `~/.pi/agent/zeron-sessions/3ac8…json`. Por tanto, el fallback de plugins puros es real, no teórico.

Lo que **no** está disponible sin el puente:

- `desktop/sessions/<id>.json` está vacío para las sesiones de Zeron (la carpeta existe, pero no hay snapshots), porque falta el marcador y, además, el feed de fichero exige `PI_PROGRAM_STATUS_APP=gentle-shell` (`extensions/gentle-desktop-feed.ts:192-194`). No se debe falsificar ese identificador.
- `setWidget` con `gentle-agents` llega al proceso, pero Zeron lo tira (`ui.rs:15-20`).
- `list_subagents` en vivo, `agents_update`, `cancel_subagent` y el hilo completo solo existen por Desktop RPC.

## 3. Matriz de viabilidad

| Capacidad | Plugin puro (hoy) | Con puente en Zeron | Evidencia |
|---|---|---|---|
| Listar perfiles y roles | Sí (`cat`/`jq`) | Sí (RPC) | `profiles.json`; `desktop-rpc.md:74` |
| Editar un perfil | Parcial (`jq` + `tee`; sin normalización) | Sí (`set_config` con revisión) | `desktop-rpc.md:341-450` |
| Aplicar perfil a la sesión viva | **No** | Sí (`apply_profile` session) | `desktop-rpc.md:1046` |
| Aplicar perfil a chats nuevos | Parcial (pin de repo + `set_default_model`) | Sí (apply/default) | `lib/agent-profile-pin.ts`; S3 |
| Pestaña dentro del selector nativo | **No** | Sí (UI nativa) | `elements.rs:14-68`; `grants.rs:141-149` |
| Modelo del chat actualizado | Sí (`set_model`) | Sí | `plugins.md:456` |
| Subagentes en vivo (estado/paso) | **No** (solo lanzamiento/fin) | Sí (`list_subagents`/eventos) | `desktop-rpc.md:860` |
| Cancelar subagente | **No** | Sí | `desktop-rpc.md:914` |
| Leer hilo del subagente | Parcial (`tail` del JSONL) | Sí (`get_subagent_thread`) | `desktop-rpc.md:946` |
| Instalar como plugin firmado | Sí | Sí (+ cambio de core) | `plugins.md:650-699` |

## 4. Opciones de arquitectura

### A. Plugins puros (sin tocar Zeron)

Dos plugins:

- **`pi-profiles`**: página en la sidebar y chip junto al composer. Lee `~/.pi/gentle-ai/profiles.json` con `cat`/`jq`. Muestra el perfil activo, el binding de la sesión y la tabla de roles. Permite editar modelos/thinking con `jq` + escritura atómica (`tee` a un temporal, `mv`). “Aplicar” hace dos cosas: `zeron.set_model` para el modelo orquestador del chat actual y `zeron.set_default_model` para chats nuevos; además escribe un pin de repositorio (`<git-common-dir>/gentle-ai/profile-pin.json` o `.pi/gentle-ai/profile.json`) para el routing de subagentes de chats nuevos.
- **`pi-subagents`**: `service.luau` que vigila `~/.pi/agent/gentle-agents/tasks` con `zeron.watch` (permiso `files.read`) y lee los ficheros con `cat`/`jq`. Un tab del panel muestra `queued`/`running`/`waiting`/terminados, agente, modelo, esfuerzo, cwd, turns, tokens y hora de inicio. Sin cancelar ni hilo en vivo.

**Pros:** se instala hoy como `.zeron-plugin`; no toca el core; todo el trabajo vive en un repo propio.
**Contras:** no cumple S3 literal (no hay pestaña en el picker) y S4 queda a granularidad de lanzamiento/fin; el consentimiento de `commands` es fuerte (`cat`, `jq`, `tee`, `mv`, `mkdir` pueden leer/escribir lo que el usuario puede); reimplementar la edición del perfil es frágil si `gentle-pi` cambia el esquema; el pin de repo no mueve el orquestador de chats nuevos por sí solo.

### B. Puente en el core de Zeron (recomendado)

Un cambio pequeño y localizado en el harness de Pi:

1. Lanzar `pi` con `GENTLE_SHELL_INTERACTIVE_HOST=1` (`crates/harness/src/pi/mod.rs:152-166`). Es el marcador documentado por `gentle-pi` para un host RPC interactivo; no es un spoof de identidad.
2. Enviar `prompt` con `/gentle:desktop {schema, requestId, method, params}` y correlacionar la respuesta `setWidget` (`gentle-desktop-rpc`). Añadir timeout, cancelación y limpieza al cerrar la sesión.
3. Exponer al engine/UI: `profiles.list`, `profiles.apply` (session/default), `profiles.set` (con revisión), `subagents.list`, `subagents.cancel`, `subagents.thread`, y eventos `agents_update` / `profile_applied`.
4. UI: pestaña “Perfiles” en el selector de modelo (nativa) y una vista de subagentes de Pi en el panel/tray. Un plugin puede seguir aportando el panel si el engine expone los datos, pero **la pestaña del picker debe ser nativa** (o un template completo), no un plugin.

**Pros:** cumple S1–S5; usa la API prevista por `gentle-pi`; sin polling de ficheros; cancelación e hilo incluidos; sobrevive a cambios de esquema porque `gentle-pi` normaliza y valida.
**Contras:** no es un plugin instalable por la pestaña de plugins; requiere fork/PR y rebuild de Zeron (o una versión parcheada); el canal Desktop RPC tiene poder real (permisos, `apply_profile`, prompts): hay que tratarlo como entrada de confianza y no dejar que la salida del agente fabrique peticiones (`desktop-rpc.md:1977-1987`).
**Coste orientativo:** 2–4 días de core + 2–3 de perfiles + 1–2 de subagentes + 1 de empaquetado, con tests.

### C. Extensión puente en Pi (no recomendada)

Una extensión de Pi que, al cargar, ponga `process.env.GENTLE_SHELL_INTERACTIVE_HOST=1` y `PI_PROGRAM_STATUS_APP=gentle-shell` para activar el feed de fichero y el inbox de acciones. Funcionaría sin tocar Zeron, pero:

- Falsifica el identificador de host (`gentle-shell`) y depende de un detalle interno.
- Se rompe si `gentle-pi` cambia la comprobación.
- Instalar una extensión en el Pi real es una modificación del entorno del usuario, precisamente lo que S6 pide evitar en pruebas.

Útil solo como spike de laboratorio, no como producto.

### D. Template en lugar de plugin

Un template de Zeron es una copia completa de la interfaz (`apps/zgx/docs/templates.md`). Podría rediseñar el selector de modelo con una pestaña de perfiles, pero seguiría sin poder aplicar el perfil a la sesión de Pi sin el puente. Además, mantener una copia de la pantalla de chat es caro y se rompe con cada actualización de Zeron. No lo recomiendo como primera vía.

## 5. Instalación de plugins en la Zeron que ya tienes

No hace falta tocar la instalación para desarrollar. El flujo real es:

- `zeron plugin new <id>` crea la carpeta en el data dir de Zeron (`~/.zeron/plugins/<id>`) y la firma como tuya. Para pruebas, usa un data dir aparte (`ZERON_ZGX_ENGINE_DATA`, `ZERON_ZGX_ENGINE_HOME`) y copia allí la carpeta; no escribas en `~/.zeron`.
- `zeron plugin sign <id>` firma; `zeron plugin verify` comprueba autoría; `zeron plugin export <id> --to <ruta>` produce un `.zeron-plugin` firmado.
- Instalación en la app: **Settings → Plugins → Install…** acepta un `.zeron-plugin`, un link a un release/paquete, o un repositorio Git (`owner/repo` o `…/tree/<rama>/<carpeta>`). Un plugin firmado con tu clave y con poderes de sandbox se activa al permitirlo; los poderes fuera del sandbox (`commands`, `service`, `models.set`, `ui.replace`) se preguntan siempre.
- Actualizaciones: deben estar firmadas por la misma clave (o otra clave viva de la cuenta); si añaden permisos, se vuelven a preguntar.
- Comunidad: no encontramos un marketplace ni un índice comunitario de plugins en la app o en su documentación; el propio texto de instalación habla de fichero, link, release o repositorio. La distribución más simple para este proyecto es un repo propio con la carpeta firmada y un release de GitHub que adjunte el `.zeron-plugin`.

Evidencia: `zeron plugin --help`; `apps/zgx/docs/plugins.md:650-699`; `apps/zgx/plugins-dev/README.md`.

## 6. Plan de implementación

### Fase 0 — Decisión y preparación (0,5 día)
- D1: elegir A o B (ver §9).
- Crear el repo de desarrollo separado (`zeron-pi-plugins`), copiar este ledger y el plan.
- Preparar el rig aislado: `ZERON_ZGX_ENGINE_DATA=/tmp/zgx-engine`, `ZERON_ZGX_ENGINE_HOME=/tmp/zgx-home`, `ZERON_ZGX_ENGINE_PORT=27881`; Pi de prueba con `PI_CODING_AGENT_DIR=$(mktemp -d)`.

### Fase 1 — Spike del Desktop RPC (1 día, solo si B)
- Arrancar un `pi --mode rpc` desechable con `GENTLE_SHELL_INTERACTIVE_HOST=1` y un `profiles.json` de fixture.
- Probar `capabilities`, `get_snapshot {sections:["profiles"]}`, `list_subagents`, `apply_profile {mode:"session"}` y `set_config` contra el fixture.
- Documentar los frames exactos y los timeouts. No usar `~/.pi` real.

### Fase 2 — Puente en el core (2–4 días, solo si B)
- `spawn`: añadir el marcador; test de que solo aplica a Pi en `rpc` y no a los hijos.
- Cliente RPC: `requestId`, correlación con `setWidget`, timeout, cancelación, cierre limpio.
- Engine/proto: métodos y eventos; tests de contrato.
- Seguridad: el stdin es confianza total; nunca construir una petición desde texto de agente/tarea.
- Regresión: la suite de Pi (`cargo test -p zeron-harness --features native-fixture`, `cargo test -p zeron-engine --lib --test misc --test e2e`).

### Fase 3 — Perfiles (2–3 días)
- UI nativa en el picker (B) o chip/página (A).
- Lectura, edición con validación y aplicación; estados de error (`unknown_profile`, `profile_apply_busy`, `profiles_unavailable`).
- Persistencia y refresco tras `profile_applied`; actualización del modelo mostrado.

### Fase 4 — Subagentes (1–2 días)
- Panel/tab: lista viva, transiciones, cancelar, hilo (B); o historial de tareas (A).
- Filtro por sesión/cwd; estados vacíos honestos; no inventar “running” para ficheros obsoletos.

### Fase 5 — Empaquetado (0,5 día)
- `zeron plugin sign` / `export`; instalar en el perfil de pruebas de Zeron; probar actualización y retirada.
- README de instalación para el usuario (archivo o link de release).

### Fase 6 — Cierre (0,5 día)
- Verificación completa, revisión independiente si toca un ítem de alto riesgo (S6: no tocar la instalación; S3/S4: contrato de datos), `Risk:` y siguiente paso.

## 7. Pruebas y aislamiento

- **Pi:** `PI_CODING_AGENT_DIR=$(mktemp -d)`; copiar solo fixtures (perfiles, settings mínimos), nunca `auth.json`. Para el spike, un proveedor mock/local; sin llamadas a proveedores reales.
- **Zeron:** perfil de datos y puerto propios; nunca `~/.zeron`, `~/.comet-native` ni el puerto de producción (27654/27655). Referencia: `apps/zgx/README.md` § "Running it" y `ZERON_ZGX_ENGINE_*`.
- **Plugins:** los ejemplos de `apps/zgx/plugins-dev/` y su rig (`plugins-dev/rig/up.sh`, `down.sh`, `ipc.mjs`) son el punto de partida para probar UI y servicios sin instalar en la app real.
- **Datos:** fixtures con los tres perfiles reales, sin secretos; tests de escritura comparan el JSON antes/después y restauran el fixture.
- **Criterio de aceptación:** cada S# con un test observable; un fallo de lectura debe mostrar un estado vacío honesto, no una lista inventada.

## 8. Riesgos

| Riesgo | Impacto | Mitigación |
|---|---|---|
| El Desktop RPC de `gentle-pi` cambia | Alto | Fijar `schema`/`capabilities`; fallar cerrado; tests de contrato |
| Falsificar `PI_PROGRAM_STATUS_APP` | Alto | No hacerlo; usar el marcador documentado y el RPC |
| `commands` da control total | Alto | Consentimiento explícito; mínimo de programas; validar y hacer backup antes de escribir |
| Esquema de perfiles cambia | Medio | Leer/escribir solo campos conocidos; conservar el resto; validar con `jq`; no reimplementar “Make default” |
| Tareas de Pi sin actualización en vivo | Medio | Etiquetar como “al lanzar/terminar”; no presentar como tiempo real |
| Mapeo chat de Zeron ↔ sesión de Pi | Medio | Emparejar por cwd + nombre + actividad; mostrar todas las sesiones si hay ambigüedad |
| Multi-dispositivo | Medio | El servicio actúa en su dispositivo; no prometer estado remoto sin sincronización |
| Firma/actualización | Bajo | Misma clave; probar instalación y update en el perfil de pruebas |

## 9. Decisiones

- **D1 (bloqueante):** ¿A o B?
  - **A — plugins puros:** se instala hoy, no toca Zeron, pero no hay pestaña en el picker ni subagentes en vivo.
  - **B — puente en el core + UI/plugins (recomendado):** cumple la solicitud; requiere fork/PR y rebuild, y el trabajo deja de ser “solo un plugin”.
- **D2:** ¿la edición de perfiles entra en la v1 o primero solo lectura + aplicar?
- **D3:** nombre/ubicación del repo de desarrollo (`zeron-pi-plugins` propuesto).

## 10. Qué necesitaría de ti

Para arrancar la implementación con B: autorización para trabajar en un fork/worktree de Zeron (sin tocar tu instalación) y, si quieres, abrir un PR upstream. Para A: confirmar que aceptas las limitaciones y el consentimiento de `commands`.

Con A o B, el primer entregable es el mismo: un spike aislado que demuestre el canal y los datos, sin escribir en tu `~/.zeron` ni en tu `~/.pi`.