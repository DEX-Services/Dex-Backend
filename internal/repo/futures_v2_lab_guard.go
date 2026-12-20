//go:build bitdx_isolated_lab

package repo

import (
	"context"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"syscall"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

var (
	futuresV2TempName     = regexp.MustCompile(`^bitdx-(wallet-v2|isolated-lab)-[A-Za-z0-9]+$`)
	futuresV2DatabaseName = regexp.MustCompile(`^bitdx_(wallet_v2|isolated_lab)_[a-z0-9_]+$`)
	futuresV2LocalRole    = regexp.MustCompile(`^bitdx_(wallet_v2|lab_owner)(_[a-z0-9]+)?$`)
)

// ValidateFuturesV2LabDBConfig must be called BEFORE opening or migrating a
// database. The database and its Unix socket must belong to the disposable
// harness. No ordinary socket, TCP host, or connection fallback is eligible.
func ValidateFuturesV2LabDBConfig(c *pgx.ConnConfig) error {
	if c == nil || len(c.Fallbacks) != 0 || c.TLSConfig != nil || c.Port == 0 ||
		!futuresV2DatabaseName.MatchString(c.Database) || !futuresV2LocalRole.MatchString(c.User) ||
		!filepath.IsAbs(c.Host) || c.Host != filepath.Clean(c.Host) {
		return errors.New("Futures V2 requires the owned temporary wallet fixture")
	}
	d, err := filepath.EvalSymlinks(c.Host)
	if err != nil || (filepath.Dir(d) != "/private/tmp" && filepath.Dir(d) != "/tmp") ||
		filepath.Base(d) != filepath.Base(c.Host) || !futuresV2TempName.MatchString(filepath.Base(d)) {
		return errors.New("Futures V2 fixture socket directory is not a dedicated temp directory")
	}
	if filepath.Dir(c.Host) != "/private/tmp" && filepath.Dir(c.Host) != "/tmp" {
		return errors.New("Futures V2 never accepts alias paths outside the system temporary directory")
	}
	if !futuresV2PrivatePath(d, true) || !futuresV2PrivatePath(filepath.Join(d, "data"), true) {
		return errors.New("Futures V2 fixture directory is not owner-only")
	}
	version, err := os.Lstat(filepath.Join(d, "data", "PG_VERSION"))
	if err != nil || !version.Mode().IsRegular() {
		return errors.New("Futures V2 fixture needs its own Postgres data directory")
	}
	socket, err := os.Lstat(filepath.Join(d, fmt.Sprintf(".s.PGSQL.%d", c.Port)))
	if err != nil || socket.Mode()&os.ModeSocket == 0 || !futuresV2Owned(socket) {
		return errors.New("Futures V2 fixture socket is missing or not owned by this process user")
	}
	return nil
}

func futuresV2PrivatePath(p string, dir bool) bool {
	i, e := os.Lstat(p)
	return e == nil && i.IsDir() == dir && i.Mode().Perm() == 0700 && futuresV2Owned(i)
}

func futuresV2Owned(i os.FileInfo) bool {
	s, ok := i.Sys().(*syscall.Stat_t)
	return ok && int(s.Uid) == os.Geteuid()
}

// ValidateFuturesV2LabPool repeats the preconnection guard and additionally
// checks the actual server identity over Unix before performing any schema
// installation or settlement query. The isolated test server has TCP disabled.
func ValidateFuturesV2LabPool(ctx context.Context, pool *pgxpool.Pool) error {
	if pool == nil {
		return errors.New("Futures V2 fixture pool is required")
	}
	c := pool.Config().ConnConfig
	if e := ValidateFuturesV2LabDBConfig(c); e != nil {
		return e
	}
	var db, user, listen, data, sockets string
	var local bool
	err := pool.QueryRow(ctx, `SELECT current_database(),current_user,
   current_setting('listen_addresses'),current_setting('data_directory'),
   current_setting('unix_socket_directories'),inet_server_addr() IS NULL`).Scan(&db, &user, &listen, &data, &sockets, &local)
	if err != nil {
		return fmt.Errorf("Futures V2 fixture identity unavailable: %w", err)
	}
	if db != c.Database || user != c.User || listen != "" || !local || strings.Contains(sockets, ",") {
		return errors.New("Futures V2 fixture identity did not match the dedicated local-only wallet")
	}
	root, e := filepath.EvalSymlinks(c.Host)
	pgdata, e2 := filepath.EvalSymlinks(data)
	socketdir, e3 := filepath.EvalSymlinks(sockets)
	if e != nil || e2 != nil || e3 != nil || pgdata != filepath.Join(root, "data") || socketdir != root {
		return errors.New("Futures V2 fixture uses a different data or socket directory")
	}
	return nil
}
