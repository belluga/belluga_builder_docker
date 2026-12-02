# Boilerplate Flutter & Laravel com Docker

Este repositório agora usa a topologia root/docker vNext extraída do Belluga
Now, mas sem manter identidade Belluga hardcoded na base genérica.

## O que a base espera

- `laravel-app/`: código do backend Laravel.
- `web-app/`: shell web estático já publicado para servir via NGINX.
- `project/`: overlays downstream-owned (`nginx/`, `laravel/`, `well-known/`).

O container root não compila mais o frontend dentro do `docker compose`. A base
assume que o projeto downstream já entrega o shell web em `web-app/`.

## Topologia

- `app`, `worker` e `scheduler` compartilham o mesmo runtime Laravel.
- `nginx` serve o backend PHP e o shell web estático.
- `mongo` + `mongo-init` são opcionais via profile `local-db`.
- `cloudflared` é opcional via profile `local-tunnel`.
- `certbot` continua restrito ao profile `production`.

## Setup rápido

1. Copie o ambiente base:

```bash
cp .env.example .env
```

2. Ajuste pelo menos `PROJECT_NAME`, `PROJECT_PREFIX`, `DOMAIN` e `CERTBOT_EMAIL`.

3. Garanta que o downstream já forneça `laravel-app/` e `web-app/`.

Na lane atual deste repositório, `laravel-app/` e `web-app/` locais são as
sources of truth dos artefatos de aplicação e de CI local.

4. Se precisar de túnel local, crie o arquivo local de segredo:

```bash
cp .env.local.tunnel.example .env.local.tunnel
```

`CLOUDFLARE_TUNNEL_TOKEN` fica apenas em `.env.local.tunnel`, não em `.env.example`.

### Domínio landlord e hosts tenant

`DOMAIN` e `laravel-app/.env:APP_URL` representam o mesmo domínio raiz do
landlord, por exemplo `yourdomain.com` e `https://yourdomain.com`.
`APP_URL` não deve receber o hostname de um tenant.

O host de um tenant é resolvido separadamente pelo registro no banco:

- `Tenant.subdomain=platform-test` resulta em
  `platform-test.yourdomain.com` quando o landlord raiz é
  `yourdomain.com`.
- Um domínio customizado precisa estar cadastrado em
  `landlord.domains.path` para o tenant correspondente.

Portanto, DNS wildcard ou ingress do túnel apenas tornam o host alcançável;
eles não criam o vínculo do tenant no banco.

### Configuracao mobile neutra

O boilerplate nao exige configuracao real de Android ou iOS, como IDs de
aplicativo, URLs de loja ou publicacao mobile. Sem uma politica mobile fornecida
pelo downstream, o endpoint generico `/open-app` preserva o alvo web original.

Uma aplicacao downstream pode publicar sua propria politica e fallback de
promocao, mas essa configuracao nao deve ser criada artificialmente no banco
ou tratada como requisito do runner generico.

## Execução local

Com Mongo local:

```bash
APP_ENV=local COMPOSE_PROFILES=local-db docker compose up -d --build
```

Sem Mongo local:

```bash
APP_ENV=local COMPOSE_PROFILES= docker compose up -d --build
```

Com túnel local:

```bash
APP_ENV=local COMPOSE_PROFILES=local-db,local-tunnel \
docker compose --env-file .env --env-file .env.local.tunnel up -d --build
```

Comandos úteis:

```bash
docker compose ps
docker compose logs -f --tail=200
docker compose exec app php artisan <comando>
docker compose exec app composer install
```

## Contratos de CI locais

O runner root de contratos fica em:

```bash
bash tools/ci/run_contract.sh --list --profile stage-full
```

Superfícies atuais:

- `stage-full`: broadest local CI Equivalent at the current root/docker boundary; ele agrega invariantes root-owned e preflight de imagens runtime, sem alegar paridade de successor fronts web/flutter/browser.
- `stage-full` falha fechado se o `laravel-app/` local ou o `web-app/` local não estiverem materializados antes do `compose config`.
- `main-proof`: separate production-lane semantic guard; após o cutover final ele preserva o mesmo corpo positivo root-owned de `stage-full`, mas continua sendo a surface explícita de prova para a lane de promoção.

Execução:

```bash
bash tools/ci/run_contract.sh --profile stage-full
bash tools/ci/run_contract.sh --profile main-proof
```

## Produção

```bash
APP_ENV=production COMPOSE_PROFILES=production docker compose up -d --build
```

`DOMAIN` e `CERTBOT_EMAIL` devem apontar para o domínio real de produção.

## Overlays downstream-owned

Use `project/` para manter identidade específica fora da base compartilhada:

- `project/nginx/routes.conf.example`: famílias extras de rota antes do fallback SPA.
  As rotas públicas gerenciadas devem incluir `# public_shell_route_id: <id>`
  dentro de cada `location` para que o harness de paridade compare NGINX e
  Laravel pelo mesmo inventário. Endpoints e famílias root-owned como
  `/open-app`, `/manifest.json` e `/icon/*` ficam fora do overlay do projeto.
- `project/laravel/public_shell_routes.example.php`: inventário das rotas
  públicas project-owned consumido pelo allowlist genérico do Laravel. O
  exemplo de `custom_public_metadata` usa de propósito um
  `service_container_id` placeholder com prefixo `project.*`; o downstream
  deve substituir ou bindar esse ID para um serviço próprio que implemente o
  contrato de extensão de metadata antes de ativar a rota de exemplo.
- `project/laravel/required_runtime_classes.example.txt`: classes críticas para a
  verificação de autoload no entrypoint.
- `project/well-known/*.example.json`: exemplos de payload para App Links /
  Universal Links.

Se `project/nginx/` estiver vazio, o `include /etc/nginx/project/*.conf` é no-op.

## Cutover Final

O seam temporário de validação específico do projeto downstream foi retirado da
base root/docker. A prova local autoritativa agora depende apenas dos
inputs locais `laravel-app/` e `web-app/`, mais as contracts root-owned em
`tools/ci/contracts/**`.

## Builder no servidor dedicado

O pacote da Release Conexão GitHub fica em [compose.builder.remote.yaml](compose.builder.remote.yaml).
O [runbook de publicação do Builder](builder-app/README.md#publicação-remota-do-builder)
descreve o ensaio obrigatório com as mesmas imagens por digest, a migração do
MongoDB e a verificação no servidor. O pacote de runtime usa Docker Compose e
um Cloudflare Tunnel autorizado. Não exige checkout ou compilação no servidor.

### Composição Builder por gitlink e digest

No host de build, use a revisão de integração do repositório Docker e resolva
somente os dois submódulos de código do Builder.

```sh
git submodule update --init -- builder-front builder-back
tools/ci/build-builder-composition.sh \
  "${PACED_READER_IMAGE:?informe a imagem PACED por digest}" \
  "${PACED_READER_SHA:?informe o commit PACED da imagem}" \
  /tmp/builder-composition.json
```

O comando usa os gitlinks do commit Docker, os contextos Git dos componentes
e Buildx para publicar em `ghcr.io/belluga`. Autentique o builder no registry
antes de executar o comando. `BUILDER_IMAGE_PREFIX` permite publicar no namespace
isolado de um ensaio. A saída usa schema 1 e associa a revisão Docker, os dois
gitlinks e cada imagem à origem e ao digest. O Reader é recebido do PACED. O
Viewer expõe o SHA do Front em `/api/build`.

No servidor, use o manifesto aprovado e os arquivos Compose, Caddy e de
configuração de runtime. Para o namespace GHCR padrão, converta os digests do
manifesto nas entradas do Compose. Forneça as demais variáveis e credenciais
pelo ambiente do servidor.

```sh
set -e
jq -e '
  .schema_version == 1 and
  (.images.viewer.image | test("^ghcr[.]io/belluga/builder-viewer@sha256:[0-9a-f]{64}$")) and
  (.images.registry.image | test("^ghcr[.]io/belluga/builder-registry@sha256:[0-9a-f]{64}$")) and
  (.images.mcp.image | test("^ghcr[.]io/belluga/builder-mcp@sha256:[0-9a-f]{64}$")) and
  (.images.reader.image | test("^ghcr[.]io/belluga/builder-project-reader@sha256:[0-9a-f]{64}$"))
' builder-composition.json >/dev/null
BUILDER_VIEWER_DIGEST="$(jq -er '.images.viewer.image | split("@sha256:")[1]' builder-composition.json)"
BUILDER_REGISTRY_DIGEST="$(jq -er '.images.registry.image | split("@sha256:")[1]' builder-composition.json)"
BUILDER_MCP_DIGEST="$(jq -er '.images.mcp.image | split("@sha256:")[1]' builder-composition.json)"
BUILDER_READER_DIGEST="$(jq -er '.images.reader.image | split("@sha256:")[1]' builder-composition.json)"
export BUILDER_VIEWER_DIGEST BUILDER_REGISTRY_DIGEST BUILDER_MCP_DIGEST BUILDER_READER_DIGEST
docker compose -f compose.builder.remote.yaml pull
docker compose -f compose.builder.remote.yaml up -d --no-build
```

A migração usa o mesmo digest do Registry. A configuração de ingress mantém
Viewer e MCP no mesmo domínio. Para o ensaio descartável, use o overlay de
smoke com referências completas por digest e portas loopback. Valide
primeiro a composição privada. Ao testar a origem do túnel, preserve e confira
o destino anterior, mantenha Cloudflare Access e restaure o roteamento após
a verificação.

As próximas etapas de CI vão validar o SHA de cada gitlink e seu resultado de CI.
Stage e Main vão usar slots blue-green, com teste de prontidão, troca de
tráfego e rollback. O manifesto é o handoff entre essas etapas.

### Controles de segurança por etapa

A preparação verifica a composição em um registry OCI de loopback e com
Mongo descartável. Os workflows e as permissões efetivas de GitHub, Atlas
e Cloudflare são verificados na lane que usa cada ambiente.

| Job ou serviço | Ref e ambiente | Capacidade e origem da credencial | Responsável e evidência |
| --- | --- | --- | --- |
| Validação de PR | PR das lanes, runner isolado | `GITHUB_TOKEN` com leitura mínima para checkout e checks. O job não recebe segredos de publicação, deploy ou runtime. | Front e Back nas lanes Dev e Stage e Docker na lane Dev. Registrar permissões por job, ações externas fixadas em SHA completo e execução sem segredos protegidos. |
| Publicação de imagens | Ref aprovada após CI do SHA exato | Escrita no pacote GHCR via credencial GitHub do job publicador autorizado. O owner da lane provisiona acesso de pull para o smoke; o owner do ambiente provisiona o acesso de pull do host candidato. | Front e Back nas lanes Dev e Stage. Registrar origem, gitlink, SHA, digest e permissões efetivas do pacote. Docker Dev confere o manifesto, a execução do CI canônico e o Reader PACED por fonte e digest. |
| Promoção de código | `dev → stage → main` | Proteção de branch e checks obrigatórios. A credencial de publicação de imagens não é reutilizada para promover código. | Front e Back em Stage e Main. Registrar ancestralidade, checks do SHA exato e digests admitidos. Main consome o pacote aprovado em Stage. |
| Deploy do Docker | `stage` e `main`, GitHub Environments separados | Runner com identidade de deploy própria do ambiente e pull dos digests aprovados. Usar proteção de ambiente e restringir actor, ref e host. Configuração de runtime vem do destino. | `builder-ci-docker-atlas-validation` e `builder-ci-main-docker`. Registrar proteção efetiva, identidade do candidato, smoke concluído, troca de tráfego e prova de rollback. |
| GitHub App e Cloudflare Access | Registry, por ambiente | `BUILDER_GITHUB_APP_CLIENT_SECRET` e PEM somente no Registry, com montagem de leitura. O destino recebe configuração própria do App e do Access por ambiente, incluindo `BUILDER_GITHUB_ACCESS_ISSUER` e `BUILDER_GITHUB_ACCESS_AUDIENCE`. Evidenciar instalação, escopo e política efetiva. | Docker Stage e Main com os responsáveis de GitHub e Cloudflare. Confirmar acesso pelo ingresso e restrição de acesso direto à origem. O smoke em loopback prova a topologia do Compose. |
| MCP e Reader | Serviços internos, por ambiente | `BUILDER_MCP_BEARER_TOKEN` somente no MCP. `DELPHI_PROJECT_READER_TOKEN` e `DELPHI_PROJECT_READER_SCOPED_PROOF_TOKEN` distintos, fornecidos somente a Registry e Reader. | Docker Stage e Main. Conferir consumidores, isolamento e respostas pelos pontos de entrada previstos, mantendo valores fora dos registros. |
| Atlas e migração | Registry e migração, por ambiente | `REGISTRY_MONGODB_URI` e `REGISTRY_CONTROL_DATABASE` são provisionados no destino por ambiente. O Compose atual passa o mesmo URI ao Registry e à migração, que prepara a base usada pelo Registry. | Docker Stage e Main com o responsável pelo Atlas. Conferir permissões efetivas e separar as identidades se a migração exigir privilégios que o Registry não precisa manter. Validar o schema com ambos os slots em cópia descartável antes da troca. |

Para repetir a prova de preparação:

1. Use o script de composição com publisher do registry descartável e confira
   a revisão PACED que originou o Reader. Passe as quatro referências completas
   do mesmo manifesto ao smoke. Em uma segunda execução do build, use um SHA
   PACED diferente com a mesma imagem Reader e confirme a falha com o caminho
   de saída ainda inexistente.
2. Suba o Compose remoto com o overlay de smoke e os marcadores sintéticos
   distintos gerados pelo runner. Antes de desmontar o projeto, use
   `docker compose ps -aq <serviço>` e compare `docker inspect -f '{{.Image}}'`
   de cada contêiner com `docker image inspect -f '{{.Id}}' <repo@digest>`.
   Inclua `registry-migrate`: ele usa a imagem do Registry e já encerrou.
3. Ainda com o projeto disponível, compare o ambiente dos contêineres
   com os consumidores da tabela, sem imprimir seus valores. Procure os
   marcadores nos logs dos serviços e na saída capturada do build e do smoke,
   no manifesto, na configuração e no histórico das imagens. Capture e filtre
   diagnósticos antes de publicar evidências. Registre apenas os resultados.

Antes de promover ou publicar, cada responsável registra a evidência indicada
na tabela. Uma execução isolada do smoke cobre a topologia privada, mas as
proteções de branch e ambiente, as permissões do Atlas e a política de acesso à
origem dependem da configuração real da lane.
