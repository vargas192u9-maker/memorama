# Memorama ético

Juego de parejas en tiempo real para dos jugadores y una persona administradora que observa. Está hecho con HTML, CSS, JavaScript y Supabase; no necesita un servidor propio.

## Cómo funciona

- La persona administradora crea una partida y comparte el código o el enlace de entrada.
- Se aceptan dos jugadores. La persona administradora no puede jugar.
- Cada pareja relaciona un concepto con su definición. La base de datos comprueba las cartas, los turnos y los puntos.
- Las funciones RPC de PostgreSQL son la única vía para cambiar la partida. Las tablas privadas no son accesibles directamente desde el navegador.
- Supabase Realtime avisa a cada dispositivo cuando cambia la partida. El navegador vuelve a pedir una vista autorizada con su token.
- Los tokens son enlaces de acceso: quien tenga el enlace de administración puede observar e iniciar; quien tenga el enlace de un jugador puede usar ese asiento.

## 1. Crear Supabase

1. Crea un proyecto en [Supabase](https://supabase.com/dashboard) usando su plan gratuito. El plan gratuito tiene límites y condiciones propios de Supabase.
2. Abre **SQL Editor → New query**.
3. Copia y ejecuta el contenido completo de [`supabase/schema.sql`](supabase/schema.sql).
4. En **Project Settings → API Keys**, copia el **Project URL** y la clave pública **publishable** (o la clave antigua `anon`). No uses `service_role` ni una secret key en este sitio.
5. Si la Data API no deja acceder a `game_pings`, abre **Settings → API / Data API** y comprueba que el esquema `public` está expuesto. La tabla ya concede solo `SELECT` a los roles públicos y tiene RLS.

El SQL crea:

- `private.games`: nombres, códigos, hashes SHA-256 de tokens, puntuación, turno y cartas. RLS está habilitado y no hay acceso directo para el navegador.
- `public.game_pings`: señales de cambio que contienen solamente el UUID de la partida y una fecha. RLS permite leerlas para que Realtime pueda notificar.
- Funciones RPC: `create_game`, `join_game`, `start_game`, `game_snapshot`, `play_card` y `resolve_mismatch`. Cada función valida su token y aplica las reglas del juego.
- Un disparador de base de datos que actualiza la señal de Realtime cada vez que cambia una partida.

El mismo SQL agrega `game_pings` a la publicación `supabase_realtime`. No hace falta activar Realtime manualmente después.

## 2. Probar en tu computadora

Para una ejecución local rápida, edita [`js/config.js`](js/config.js) y escribe el URL y la clave pública de Supabase:

```js
window.MEMORAMA_CONFIG = {
  url: "https://TU-PROYECTO.supabase.co",
  anonKey: "TU_CLAVE_PUBLISHABLE_O_ANON"
};
```

Abre `index.html` mediante un servidor local de archivos estáticos. Si tienes Node.js, puedes usar `npx serve .` desde esta carpeta. También puedes usar la extensión Live Server de VS Code.

## 3. Publicar en GitHub

Desde la carpeta del proyecto:

```bash
git init
git add .
git commit -m "Memorama ético multijugador"
git branch -M main
git remote add origin https://github.com/TU-USUARIO/memorama-etico.git
git push -u origin main
```

La clave pública puede aparecer en el cliente; la seguridad depende de RLS y de las funciones que validan tokens. Nunca guardes una clave `service_role` o una secret key en este repositorio.

## 4. Desplegar en Vercel

1. En Vercel, elige **Add New → Project** e importa el repositorio de GitHub.
2. En **Settings → Environment Variables**, crea estas variables para **Production**, **Preview** y **Development**:

   - `SUPABASE_URL` — Project URL.
   - `SUPABASE_ANON_KEY` — clave pública publishable o `anon`.

3. Configura el comando de compilación como `npm run build` y el directorio de salida como `dist`. El archivo `vercel.json` ya contiene esos valores.
4. Pulsa **Deploy**. Comparte la URL pública: el administrador entra y crea una sala; los jugadores abren **Unirse a partida** y escriben el código.

El script de compilación toma las variables de Vercel y genera `dist/js/config.js`; ese archivo está en `.gitignore` junto con `dist/`. Los cambios a las variables requieren un nuevo despliegue.

También puedes compilar localmente en PowerShell:

```powershell
$env:SUPABASE_URL = "https://TU-PROYECTO.supabase.co"
$env:SUPABASE_ANON_KEY = "TU_CLAVE_PUBLISHABLE_O_ANON"
npm run build
```

## Reglas del juego

- El servidor de base de datos baraja las 16 cartas al comenzar.
- Las cartas boca abajo no devuelven su texto ni el identificador de su pareja al navegador.
- Una pareja válida suma un punto y conserva el turno.
- Una pareja incorrecta permanece visible al menos un segundo; después el turno cambia.
- Al encontrar las ocho parejas, la base de datos calcula el ganador o el empate.
- No se guarda información personal aparte del nombre elegido y los datos de la partida.

## Estructura

```text
.
├── index.html
├── css/styles.css
├── js/app.js
├── js/config.js
├── scripts/build.js
├── supabase/schema.sql
├── package.json
├── vercel.json
└── README.md
```

## Ayuda con errores

- **“Conecta Supabase”**: revisa `js/config.js` localmente o las variables de Vercel y vuelve a desplegar.
- **“No existe una partida”**: verifica el código de cinco caracteres.
- **No se actualiza en tiempo real**: confirma que `game_pings` aparece en la publicación `supabase_realtime`, que `public` está expuesto a la Data API y que la política SELECT de RLS sigue habilitada.
- **Ya hay dos jugadores**: solo se puede ocupar cada partida una vez; el administrador crea otra para una nueva ronda.

