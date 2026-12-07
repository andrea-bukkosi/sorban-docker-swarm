# Sorban · Docker Swarm projekt

A Sorban egy magyar nyelvű feladatkezelő. A webes felületen új feladat rögzíthető, visszaolvasható, készre jelölhető és állapot szerint szűrhető. A felület ugyanazon a HTTP-eredeten éri el az API-t.

## Architektúra

```mermaid
flowchart LR
    U[Böngésző] -->|Nyilvános HTTPS| T[Cloudflare Quick Tunnel]
    subgraph H["Egy Linux Swarm manager node"]
        W["web: Nginx<br/>1 replika · ingress 8080"]
        A["api: Flask + Gunicorn<br/>2 állapotmentes replika"]
        D["db: PostgreSQL<br/>1 replika"]
        V[(sorban_postgres_data)]
        S[Docker secret]
        W -->|web_api overlay · api:8000| A
        A -->|belső api_db overlay · db:5432| D
        D --> V
        S -.-> A
        S -.-> D
    end
    T -->|HTTP 8080| W
```

| Szolgáltatás | Szerep |
|---|---|
| `web` | Nginx szolgálja ki a HTML/CSS/JS fájlokat, és az `/api/` kéréseket az `api` Swarm-névre továbbítja. Ez az egyetlen publikált alkalmazásport. |
| `api` | Saját image, két replika. Listáz, rögzít és módosít; nincs helyi alkalmazásállapota. |
| `db` | PostgreSQL és névvel ellátott volume. Az első indításkor a `config/init.sql` hozza létre a táblát. |

Mindhárom service healthchecket és Swarm restart policyt használ. Az API saját ellenőrzése szándékosan nem az adatbázist teszteli: a DB rövid leállása ne indítsa újra az összes API-replikát. A tényleges lánc ellenőrzése: `GET /api/tasks`. Az API és az adatbázis közös titkot kap a `/run/secrets` alatt; ennek értéke nem kerül a forrásba.

## Build és Swarm-telepítés

Előfeltétel: működő **Linux Docker Engine** (Windows alatt például Docker Desktop/WSL2 engedélyezett virtualizációval, vagy Linux VM), Swarm manager jogosultság, PowerShell 5.1/7, internetes hozzáférés az image-ekhez, és szabad helyi 8080-as és 5000-es port a Docker-hoston. Az első indítást a manageren vagy az arra mutató Docker-kontextussal végezd.

```powershell
docker info
./scripts/deploy.ps1
docker stack services sorban
docker stack ps sorban
```

Ha Windows PowerShellben a szkriptfuttatás alapértelmezésben tiltott, indítsd egyszeri folyamatbeállítással: `powershell -NoProfile -ExecutionPolicy Bypass -File ./scripts/deploy.ps1`. Ez nem változtatja meg a gép tartós beállítását.

A szkript szükség esetén Swarmot inicializál, felcímkézi a DB node-ját, a manager loopback címén elindít egy külön registryt, létrehozza a véletlen DB-secretet, majd **build → push → stack deploy** sorrendben telepít. A stacknek nem kell Dockerfile-t építenie. Egyetlen node esetén a `127.0.0.1:5000/taskboard-api:1.0.0` registry-hivatkozás a node számára elérhető. A registry nem része a három alkalmazásszolgáltatásnak. A Swarm alapból elfogadja a loopback registryt HTTP-n.

Ha a Swarm inicializálása több interfész miatt címet kér, add meg a manager címét: `./scripts/deploy.ps1 -AdvertiseAddress <manager-ip>`. Több node vagy külső registry esetén a `docker login <registry>` után használd az `-ApiImage <registry>/<névtér>/taskboard-api:1.0.0` kapcsolót. A DB node-címke csak azon az egy node-on legyen beállítva, ahol a volume található. Docker config módosításakor verziózd az érintett config kulcsát és a service hivatkozását is a stackfájlban, mert a Swarm configok tartalma nem módosítható helyben.

Helyi alkalmazás: **http://localhost:8080** a Docker-hoston, vagy a megfelelő host-címen/porttovábbítással. A rendszer kész, ha a service-ek replikaszámai `1/1`, `2/2`, `1/1`, és az `/api/tasks` válaszol.

## Nyilvános URL

- **Bemutatóalkalmazás:** [Sorban](https://mix-lens-calculated-dubai.trycloudflare.com)
- **Forráskód:** [ideiglenes, csak olvasható Git-tükör](https://arctic-hamilton-skills-traffic.trycloudflare.com/sorban.git/)

```bash
git clone https://arctic-hamilton-skills-traffic.trycloudflare.com/sorban.git
```

Mindkét cím a bemutatógép futásától függ. A Git-tükör HTTPS-en klónozható, de nem fogad push műveletet, és nem állandó GitHub-tárhely.

Az aktuális bemutatólinket a tunnel indításakor írja ki a Cloudflare. A tunnel nem futtatja a konténereket: a futó Swarm webszolgáltatásához továbbít.

```text
cloudflared tunnel --url http://127.0.0.1:8080
```

A parancsot azon a gépen futtasd, amelyik eléri a fenti helyi címet. A kiírt `https://….trycloudflare.com` URL-t nyisd meg másik hálózatról is, és az aktuális címet add le. A link csak addig él, amíg a stack és a tunnel fut; a tunnel újraindítása új címet adhat. A bemutató után a tunnel a terminálban `Ctrl+C`-vel leállítható.

## Teszt és bemutató

1. A webes felületen adj hozzá egy tesztfeladatot, frissítsd az oldalt, és ellenőrizd, hogy a feladat megmaradt. Jelöld készre és nézd meg az **Elkészültek** szűrőt.
2. Két API-replikáról indulva futtasd az alábbi ellenőrzést. A szkript az API-n keresztül tesztadatot rögzít, 2-ről 3-ra skáláz, leállít egy API-konténert, igazolja a konténer pótlását, majd újralétrehozza a DB taskot és visszaolvassa ugyanazt a rekordot. Egyetlen node-on futtasd, mert az egészségi állapotot az adott Docker engine konténereiből ellenőrzi.

```powershell
./scripts/test-swarm.ps1 | Tee-Object -FilePath swarm-teszt.log
# Vagy a már élő tunnel URL-jét is ellenőrizve:
./scripts/test-swarm.ps1 -PublicUrl 'https://AZ-AKTUALIS-URL.trycloudflare.com'
```

3. Nyisd meg az aktuális publikus URL-t böngészőből, lehetőleg mobilinternetről is. Készíts képet a felületről és mentsd az automatizált teszt kimenetét.

A szkript 3 API-replikát hagy futni; ismétlés előtt állítsd vissza: `docker service scale sorban_api=2`. A stack leállítása: `docker stack rm sorban`. Ez **nem** törli a DB volume-ját. Ne töröld a DB-secretet vagy a volume-ot, ha újratelepítéskor a meglévő adatokat használod.

Az első bemutatótelepítés a Windows gépen futó Debian–QEMU virtuális gépen készült. Ezen a gépen a futó VM managerét a helyi SSH-porttovábbításon éred el (más gépen a saját Docker-kontextusodat használd):

```powershell
$env:DOCKER_HOST = 'tcp://127.0.0.1:23750'
docker node ls
docker stack services sorban
docker stack ps sorban
```

## Korlátozások

- Egynode-os bemutató: konténerhiba után van automatikus pótlás, de node-kiesés ellen nincs magas rendelkezésre állás. A PostgreSQL volume lokális, ezért a perzisztenciateszt ugyanazon a node-on érvényes; ez nem biztonsági mentés.
- A nyilvános tábla közös, nincs felhasználói fiók; csak tesztadatot használj. Legfeljebb 200 feladat rögzíthető. A fejlesztői registry a Docker-host loopback interfészére van kötve; csak a webportot tegyük elérhetővé.
- A [PDF-jelentés](./Sorban-projektjelentes.pdf) tartalmazza a teszteredményeket. A Git-tárhely linkjét és az éppen működő tunnel URL-jét a beadásban külön is meg kell adni. Privát repóhoz az oktatónak hozzáférést kell biztosítani.
