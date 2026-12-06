#!/usr/bin/env bash
set -euo pipefail

echo "===> 1. Atualizando pacotes e instalando dependências base..."
sudo apt-get update -y
sudo apt-get install -y ca-certificates curl gnupg lsb-release unzip psmisc

echo "===> 2. Instalando Docker Engine e Docker Compose..."
sudo install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/ubuntu/gpg | sudo gpg --dearmor --yes -o /etc/apt/keyrings/docker.gpg
sudo chmod a+r /etc/apt/keyrings/docker.gpg
echo \
  "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/ubuntu \
  $(. /etc/os-release && echo "$VERSION_CODENAME") stable" | \
  sudo tee /etc/apt/sources.list.d/docker.list > /dev/null
sudo apt-get update -y
sudo apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin

sudo usermod -aG docker "$USER"
sudo systemctl enable --now docker

echo "===> 3. Instalando MySQL Server..."
sudo apt-get install -y mysql-server
sudo systemctl enable --now mysql

echo "===> 4. Configurando bind-address para 0.0.0.0 (liberar para containers Docker)..."
sudo sed -i 's/^bind-address\s*=.*/bind-address = 0.0.0.0/' /etc/mysql/mysql.conf.d/mysqld.cnf || true
sudo systemctl restart mysql

# ---------------------------------------------------------------------------
# Função que executa SQL (lido do stdin) no MySQL.
# Tenta primeiro via socket (sudo mysql); se o root já tiver senha, usa -proot.
# Os erros NÃO são escondidos.
# ---------------------------------------------------------------------------
run_mysql() {
    if sudo mysql -e "SELECT 1" >/dev/null 2>&1; then
        sudo mysql "$@"
    elif mysql -uroot -proot -e "SELECT 1" >/dev/null 2>&1; then
        mysql -uroot -proot "$@"
    else
        echo "ERRO: não consegui conectar no MySQL nem via 'sudo mysql' nem com root/root." >&2
        echo "Veja: sudo systemctl status mysql  e  sudo journalctl -u mysql -n 50" >&2
        return 1
    fi
}

echo "===> 5a. Criando banco e configurando usuário root..."
run_mysql << 'EOSQL'
CREATE DATABASE IF NOT EXISTS boost CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

ALTER USER 'root'@'localhost' IDENTIFIED WITH caching_sha2_password BY 'root';
CREATE USER IF NOT EXISTS 'root'@'%' IDENTIFIED BY 'root';
ALTER USER 'root'@'%' IDENTIFIED BY 'root';
GRANT ALL PRIVILEGES ON *.* TO 'root'@'%' WITH GRANT OPTION;
GRANT ALL PRIVILEGES ON *.* TO 'root'@'localhost' WITH GRANT OPTION;
FLUSH PRIVILEGES;
EOSQL

echo "===> 5b. Criando tabelas..."
run_mysql boost << 'EOSQL'
CREATE TABLE IF NOT EXISTS professor (
    id_professor INT AUTO_INCREMENT PRIMARY KEY,
    nome VARCHAR(45) NOT NULL,
    email VARCHAR(45) NOT NULL,
    telefone VARCHAR(20) NOT NULL,
    senha VARCHAR(255) NULL,
    codigo_acesso VARCHAR(12) NULL UNIQUE,
    ativo TINYINT DEFAULT 1
);

CREATE TABLE IF NOT EXISTS turma (
    id_turma INT AUTO_INCREMENT PRIMARY KEY,
    nome_turma VARCHAR(45) NOT NULL,
    nivel VARCHAR(45),
    limite_alunos INT,
    tipo VARCHAR(45),
    professor_id_professor INT,
    CONSTRAINT fk_turma_professor FOREIGN KEY (professor_id_professor)
        REFERENCES professor(id_professor)
);

CREATE TABLE IF NOT EXISTS aluno (
    id_aluno INT AUTO_INCREMENT PRIMARY KEY,
    nome VARCHAR(100) NOT NULL,
    email VARCHAR(100) NOT NULL,
    telefone VARCHAR(20),
    nivel VARCHAR(45),
    senha VARCHAR(255) NULL,
    codigo_acesso VARCHAR(12) NULL UNIQUE,
    ativo TINYINT DEFAULT 1
);

CREATE TABLE IF NOT EXISTS horario (
    id_horario INT AUTO_INCREMENT PRIMARY KEY,
    dia_semana VARCHAR(45) NOT NULL,
    hora_inicio TIME NOT NULL,
    hora_fim TIME NOT NULL
);

CREATE TABLE IF NOT EXISTS disponibilidade_professor (
    professor_id_professor INT NOT NULL,
    horario_id_horario INT NOT NULL,
    is_disponivel BOOLEAN NOT NULL DEFAULT TRUE,
    PRIMARY KEY (professor_id_professor, horario_id_horario),
    CONSTRAINT fk_disp_prof FOREIGN KEY (professor_id_professor) REFERENCES professor(id_professor),
    CONSTRAINT fk_disp_prof_horario FOREIGN KEY (horario_id_horario) REFERENCES horario(id_horario)
);

CREATE TABLE IF NOT EXISTS disponibilidade_aluno (
    horario_id_horario INT NOT NULL,
    aluno_id_aluno INT NOT NULL,
    is_disponivel BOOLEAN NOT NULL DEFAULT TRUE,
    PRIMARY KEY (horario_id_horario, aluno_id_aluno),
    CONSTRAINT fk_disp_aluno_horario FOREIGN KEY (horario_id_horario) REFERENCES horario(id_horario),
    CONSTRAINT fk_disp_aluno_aluno FOREIGN KEY (aluno_id_aluno) REFERENCES aluno(id_aluno)
);

CREATE TABLE IF NOT EXISTS disponibilidade_turma (
    turma_id_turma INT NOT NULL,
    horario_id_horario INT NOT NULL,
    PRIMARY KEY (turma_id_turma, horario_id_horario),
    CONSTRAINT fk_disp_turma FOREIGN KEY (turma_id_turma) REFERENCES turma(id_turma),
    CONSTRAINT fk_disp_turma_horario FOREIGN KEY (horario_id_horario) REFERENCES horario(id_horario)
);

CREATE TABLE IF NOT EXISTS contrato (
    id_contrato INT AUTO_INCREMENT PRIMARY KEY,
    data_inicio DATE NOT NULL,
    data_fim DATE NOT NULL,
    vencimento_notificado_em DATETIME NULL,
    tipo VARCHAR(45),
    link_da_aula VARCHAR(255) NULL,
    professor_id_professor INT NULL,
    aluno_id_aluno INT NULL,
    turma_id_turma INT NULL,
    CONSTRAINT fk_contrato_professor FOREIGN KEY (professor_id_professor) REFERENCES professor(id_professor),
    CONSTRAINT fk_contrato_aluno FOREIGN KEY (aluno_id_aluno) REFERENCES aluno(id_aluno),
    CONSTRAINT fk_contrato_turma FOREIGN KEY (turma_id_turma) REFERENCES turma(id_turma)
);

CREATE TABLE IF NOT EXISTS ids_horario_contrato (
    contrato_id_contrato INT NOT NULL,
    horario_id_horario INT NOT NULL,
    PRIMARY KEY (contrato_id_contrato, horario_id_horario),
    CONSTRAINT fk_horario_contrato_id FOREIGN KEY (contrato_id_contrato) REFERENCES contrato(id_contrato),
    CONSTRAINT fk_horario_contrato_horario FOREIGN KEY (horario_id_horario) REFERENCES horario(id_horario)
);

CREATE TABLE IF NOT EXISTS aula (
    id_aula INT AUTO_INCREMENT PRIMARY KEY,
    data DATE NOT NULL,
    presenca TINYINT DEFAULT 0,
    status VARCHAR(45),
    hora_inicio TIME,
    hora_fim TIME,
    contrato_id_contrato INT NOT NULL,
    CONSTRAINT fk_aula_contrato FOREIGN KEY (contrato_id_contrato) REFERENCES contrato(id_contrato) ON DELETE CASCADE
);

CREATE TABLE IF NOT EXISTS logs (
    id_log INT AUTO_INCREMENT PRIMARY KEY,
    acao VARCHAR(50),
    descricao TEXT,
    data_hora TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    aula_id_aula INT,
    CONSTRAINT fk_logs_aula FOREIGN KEY (aula_id_aula) REFERENCES aula(id_aula) ON DELETE CASCADE
);

CREATE TABLE IF NOT EXISTS comunicado (
    id_comunicado INT AUTO_INCREMENT PRIMARY KEY,
    titulo VARCHAR(100) NOT NULL,
    texto TEXT NOT NULL,
    data_criacao DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    professor_id_professor INT NULL,
    CONSTRAINT fk_comunicado_professor FOREIGN KEY (professor_id_professor)
        REFERENCES professor(id_professor)
);

CREATE TABLE IF NOT EXISTS permissao (
    id_permissao INT AUTO_INCREMENT PRIMARY KEY,
    nome VARCHAR(45) NOT NULL UNIQUE
);

CREATE TABLE IF NOT EXISTS professor_permissao (
    professor_id_professor INT NOT NULL,
    permissao_id_permissao INT NOT NULL,
    PRIMARY KEY (professor_id_professor, permissao_id_permissao),
    CONSTRAINT fk_prof_perm_professor FOREIGN KEY (professor_id_professor)
        REFERENCES professor(id_professor) ON DELETE CASCADE,
    CONSTRAINT fk_prof_perm_permissao FOREIGN KEY (permissao_id_permissao)
        REFERENCES permissao(id_permissao)
);
EOSQL

echo "===> 5c. Carga inicial de horários (somente se a tabela estiver vazia)..."
TOTAL_HORARIOS=$(run_mysql -N -B boost -e "SELECT COUNT(*) FROM horario;")
if [ "$TOTAL_HORARIOS" -eq 0 ]; then
    {
        echo "INSERT INTO horario (dia_semana, hora_inicio, hora_fim) VALUES"
        first=1
        for dia in "Segunda-feira" "Terça-feira" "Quarta-feira" "Quinta-feira" "Sexta-feira" "Sábado" "Domingo"; do
            for h in $(seq 6 22); do
                [ $first -eq 0 ] && echo ","
                first=0
                printf "('%s', '%02d:00:00', '%02d:00:00')" "$dia" "$h" "$((h + 1))"
            done
        done
        echo ";"
    } > /tmp/horarios.sql
    run_mysql boost < /tmp/horarios.sql
    rm -f /tmp/horarios.sql
    echo "Horários inseridos."
else
    echo "Tabela horario já possui dados ($TOTAL_HORARIOS), pulando."
fi

echo "===> 5d. Permissões e usuário administrador..."
run_mysql boost << 'EOSQL'
INSERT IGNORE INTO permissao (nome) VALUES
('TELA_GERAL'),
('TELA_AGENDA'),
('TELA_DASHBOARD'),
('TELA_PROFESSORES'),
('TELA_TURMAS'),
('TELA_ALUNOS'),
('TELA_CONTRATOS');

INSERT INTO professor (nome, email, telefone, senha, codigo_acesso, ativo)
SELECT 'Administrador', 'admin@sptech.school', '11999999999',
       '$2a$12$F03Vd6gjrLJRC8jzliUfA.oA4i248BIfEEejMxwQpZQZJiSC1/KAC', NULL, 1
WHERE NOT EXISTS (SELECT 1 FROM professor WHERE email = 'admin@sptech.school');

INSERT IGNORE INTO professor_permissao (professor_id_professor, permissao_id_permissao)
SELECT p.id_professor, perm.id_permissao
FROM professor p
CROSS JOIN permissao perm
WHERE p.email = 'admin@sptech.school';
EOSQL

echo "===> 6. Validando conexões, tabelas e cargas iniciais..."
docker --version
docker compose version
mysql -u root -proot -h 127.0.0.1 -D boost -e "
SELECT VERSION(), CURRENT_USER();
SHOW TABLES;
SELECT COUNT(*) AS total_horarios FROM horario;
SELECT COUNT(*) AS total_permissoes FROM permissao;
SELECT COUNT(*) AS total_admins FROM professor WHERE email = 'admin@sptech.school';
" 2>&1 | grep -v "Using a password"

echo "===> Setup completo concluído com sucesso!"
echo "OBS: rode 'newgrp docker' ou saia e entre de novo no SSH para usar docker sem sudo."
