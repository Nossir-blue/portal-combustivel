
-- portal_combustiveis.sql
-- Schema for Portal de Acompanhamento de Combustíveis e Gás
-- PostgreSQL DDL (no seed data)

-- 1) Extensions and database
-- Note: create the database outside this script if needed:
-- CREATE DATABASE portal_combustiveis;
-- then connect to it and run this script.

CREATE EXTENSION IF NOT EXISTS "uuid-ossp";
CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- Schemas
CREATE SCHEMA IF NOT EXISTS auth;
CREATE SCHEMA IF NOT EXISTS core;
CREATE SCHEMA IF NOT EXISTS audit;
CREATE SCHEMA IF NOT EXISTS billing;

-- 2) Enum types
CREATE TYPE auth.user_type AS ENUM ('admin','posto','cliente','petrolifera');
CREATE TYPE core.reserva_status AS ENUM ('pendente','confirmada','concluida','cancelada');
CREATE TYPE billing.payment_method AS ENUM ('multicaixa','e-kwanza','visa','transferencia');
CREATE TYPE billing.payment_status AS ENUM ('pendente','pago','falhado','reembolsado');

-- 3) RBAC: roles and permissions
CREATE TABLE auth.role (
  id uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
  name TEXT NOT NULL UNIQUE,
  description TEXT
);

CREATE TABLE auth.permission (
  id uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
  name TEXT NOT NULL UNIQUE,
  description TEXT
);

CREATE TABLE auth.role_permission (
  role_id uuid NOT NULL REFERENCES auth.role(id) ON DELETE CASCADE,
  permission_id uuid NOT NULL REFERENCES auth.permission(id) ON DELETE CASCADE,
  PRIMARY KEY (role_id, permission_id)
);

-- 4) Users
CREATE TABLE auth.user_account (
  id uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
  nome VARCHAR(150) NOT NULL,
  email VARCHAR(255) NOT NULL UNIQUE,
  senha_hash TEXT NOT NULL,
  telefone VARCHAR(30),
  tipo auth.user_type NOT NULL DEFAULT 'cliente',
  data_registo TIMESTAMPTZ NOT NULL DEFAULT now(),
  ativo BOOLEAN NOT NULL DEFAULT TRUE
);

CREATE TABLE auth.user_role (
  user_id uuid REFERENCES auth.user_account(id) ON DELETE CASCADE,
  role_id uuid REFERENCES auth.role(id) ON DELETE CASCADE,
  PRIMARY KEY (user_id, role_id)
);

CREATE TABLE auth.session_token (
  id uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
  user_id uuid REFERENCES auth.user_account(id) ON DELETE CASCADE,
  token TEXT NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  expires_at TIMESTAMPTZ
);

-- 5) Petrolíferas and Postos
CREATE TABLE core.petrolifera (
  id uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
  nome VARCHAR(200) NOT NULL UNIQUE,
  descricao TEXT,
  website VARCHAR(255),
  contacto VARCHAR(100),
  data_registo TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE core.posto (
  id uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
  nome VARCHAR(200) NOT NULL,
  id_petrolifera uuid REFERENCES core.petrolifera(id) ON DELETE SET NULL,
  id_responsavel uuid REFERENCES auth.user_account(id) ON DELETE SET NULL,
  endereco TEXT,
  latitude DECIMAL(10,8),
  longitude DECIMAL(11,8),
  ativo BOOLEAN NOT NULL DEFAULT TRUE,
  criado_em TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE core.horario_funcionamento (
  id uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
  id_posto uuid REFERENCES core.posto(id) ON DELETE CASCADE,
  dia_semana SMALLINT NOT NULL CHECK (dia_semana BETWEEN 0 AND 6),
  abertura TIME NOT NULL,
  fechamento TIME NOT NULL,
  aberto BOOLEAN NOT NULL DEFAULT TRUE
);

-- 6) Combustíveis, Preços e Histórico
CREATE TABLE core.combustivel (
  id uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
  tipo VARCHAR(100) NOT NULL UNIQUE,
  unidade_medida VARCHAR(20) NOT NULL DEFAULT 'litro'
);

CREATE TABLE core.preco (
  id uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
  id_posto uuid NOT NULL REFERENCES core.posto(id) ON DELETE CASCADE,
  id_combustivel uuid NOT NULL REFERENCES core.combustivel(id) ON DELETE CASCADE,
  valor_unitario NUMERIC(12,2) NOT NULL CHECK (valor_unitario >= 0),
  data_vigencia DATE NOT NULL DEFAULT CURRENT_DATE,
  atualizado_em TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (id_posto, id_combustivel, data_vigencia)
);

CREATE TABLE audit.preco_history (
  id uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
  id_preco uuid,
  id_posto uuid,
  id_combustivel uuid,
  valor_unitario NUMERIC(12,2),
  data_vigencia DATE,
  atualizado_em TIMESTAMPTZ,
  operacao VARCHAR(10) NOT NULL,
  operado_por uuid REFERENCES auth.user_account(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- 7) Estoque e Histórico
CREATE TABLE core.estoque (
  id uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
  id_posto uuid NOT NULL REFERENCES core.posto(id) ON DELETE CASCADE,
  id_combustivel uuid NOT NULL REFERENCES core.combustivel(id) ON DELETE CASCADE,
  quantidade NUMERIC(14,3) NOT NULL CHECK (quantidade >= 0),
  unidade VARCHAR(20) DEFAULT 'litro',
  ultima_atualizacao TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (id_posto, id_combustivel)
);

CREATE TABLE audit.estoque_history (
  id uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
  id_estoque uuid,
  id_posto uuid,
  id_combustivel uuid,
  quantidade NUMERIC(14,3),
  ultima_atualizacao TIMESTAMPTZ,
  operacao VARCHAR(10) NOT NULL,
  operado_por uuid REFERENCES auth.user_account(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- 8) Reservas e Pagamentos
CREATE TABLE core.reserva (
  id uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
  id_usuario uuid NOT NULL REFERENCES auth.user_account(id) ON DELETE CASCADE,
  id_posto uuid NOT NULL REFERENCES core.posto(id) ON DELETE CASCADE,
  id_combustivel uuid NOT NULL REFERENCES core.combustivel(id) ON DELETE CASCADE,
  quantidade NUMERIC(14,3) NOT NULL CHECK (quantidade > 0),
  status core.reserva_status NOT NULL DEFAULT 'pendente',
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  atualizado_em TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE billing.pagamento (
  id uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
  id_reserva uuid NOT NULL REFERENCES core.reserva(id) ON DELETE CASCADE,
  valor_total NUMERIC(14,2) NOT NULL CHECK (valor_total >= 0),
  metodo billing.payment_method NOT NULL,
  status billing.payment_status NOT NULL DEFAULT 'pendente',
  referencia_externa TEXT,
  criado_em TIMESTAMPTZ NOT NULL DEFAULT now(),
  atualizado_em TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- 9) Audit genérico
CREATE TABLE audit.action_log (
  id uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
  entidade TEXT NOT NULL,
  entidade_id uuid,
  operacao TEXT NOT NULL,
  detalhes JSONB,
  operado_por uuid REFERENCES auth.user_account(id),
  criado_em TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- 10) Trigger functions for history
CREATE OR REPLACE FUNCTION audit.log_estoque_changes()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    INSERT INTO audit.estoque_history(id_estoque, id_posto, id_combustivel, quantidade, ultima_atualizacao, operacao, operado_por)
    VALUES (NEW.id, NEW.id_posto, NEW.id_combustivel, NEW.quantidade, NEW.ultima_atualizacao, 'INSERT', current_setting('app.current_user' , true)::uuid);
    RETURN NEW;
  ELSIF TG_OP = 'UPDATE' THEN
    INSERT INTO audit.estoque_history(id_estoque, id_posto, id_combustivel, quantidade, ultima_atualizacao, operacao, operado_por)
    VALUES (NEW.id, NEW.id_posto, NEW.id_combustivel, NEW.quantidade, NEW.ultima_atualizacao, 'UPDATE', current_setting('app.current_user' , true)::uuid);
    RETURN NEW;
  ELSIF TG_OP = 'DELETE' THEN
    INSERT INTO audit.estoque_history(id_estoque, id_posto, id_combustivel, quantidade, ultima_atualizacao, operacao, operado_por)
    VALUES (OLD.id, OLD.id_posto, OLD.id_combustivel, OLD.quantidade, OLD.ultima_atualizacao, 'DELETE', current_setting('app.current_user' , true)::uuid);
    RETURN OLD;
  END IF;
END;
$$;

CREATE TRIGGER trg_estoque_history
AFTER INSERT OR UPDATE OR DELETE ON core.estoque
FOR EACH ROW EXECUTE FUNCTION audit.log_estoque_changes();

CREATE OR REPLACE FUNCTION audit.log_preco_changes()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    INSERT INTO audit.preco_history(id_preco, id_posto, id_combustivel, valor_unitario, data_vigencia, atualizado_em, operacao, operado_por)
    VALUES (NEW.id, NEW.id_posto, NEW.id_combustivel, NEW.valor_unitario, NEW.data_vigencia, NEW.atualizado_em, 'INSERT', current_setting('app.current_user' , true)::uuid);
    RETURN NEW;
  ELSIF TG_OP = 'UPDATE' THEN
    INSERT INTO audit.preco_history(id_preco, id_posto, id_combustivel, valor_unitario, data_vigencia, atualizado_em, operacao, operado_por)
    VALUES (NEW.id, NEW.id_posto, NEW.id_combustivel, NEW.valor_unitario, NEW.data_vigencia, NEW.atualizado_em, 'UPDATE', current_setting('app.current_user' , true)::uuid);
    RETURN NEW;
  ELSIF TG_OP = 'DELETE' THEN
    INSERT INTO audit.preco_history(id_preco, id_posto, id_combustivel, valor_unitario, data_vigencia, atualizado_em, operacao, operado_por)
    VALUES (OLD.id, OLD.id_posto, OLD.id_combustivel, OLD.valor_unitario, OLD.data_vigencia, OLD.atualizado_em, 'DELETE', current_setting('app.current_user' , true)::uuid);
    RETURN OLD;
  END IF;
END;
$$;

CREATE TRIGGER trg_preco_history
AFTER INSERT OR UPDATE OR DELETE ON core.preco
FOR EACH ROW EXECUTE FUNCTION audit.log_preco_changes();

-- 11) Indexes and materialized view for public map
CREATE INDEX IF NOT EXISTS idx_posto_lat_lng ON core.posto(latitude, longitude);
CREATE INDEX IF NOT EXISTS idx_estoque_posto_comb ON core.estoque(id_posto, id_combustivel);
CREATE INDEX IF NOT EXISTS idx_preco_posto_comb ON core.preco(id_posto, id_combustivel, data_vigencia);

CREATE MATERIALIZED VIEW IF NOT EXISTS core.mv_posto_publico AS
SELECT p.id AS id_posto,
       p.nome,
       p.endereco,
       p.latitude,
       p.longitude,
       jsonb_agg(jsonb_build_object(
         'id_combustivel', c.id,
         'tipo', c.tipo,
         'preco', coalesce(pr.valor_unitario, 0),
         'quantidade', coalesce(e.quantidade, 0)
       )) AS combustiveis,
       max(p.criado_em) as criado_em
FROM core.posto p
LEFT JOIN core.estoque e ON e.id_posto = p.id
LEFT JOIN core.combustivel c ON c.id = e.id_combustivel
LEFT JOIN core.preco pr ON pr.id_posto = p.id AND pr.id_combustivel = c.id
WHERE p.ativo = true
GROUP BY p.id;

-- Note: refresh materialized view with REFRESH MATERIALIZED VIEW CONCURRENTLY core.mv_posto_publico;

-- 12) Administrative helper: function to set current app user (for audits)
CREATE OR REPLACE FUNCTION auth.set_app_user(uuid) RETURNS TEXT AS $$
BEGIN
  PERFORM set_config('app.current_user', $1::text, true);
  RETURN current_setting('app.current_user');
END;
$$ LANGUAGE plpgsql;

-- End of file
