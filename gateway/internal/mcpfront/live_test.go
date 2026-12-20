package mcpfront

import (
	"context"
	"net/http"
	"os"
	"os/exec"
	"sort"
	"strings"
	"testing"
	"time"

	"github.com/modelcontextprotocol/go-sdk/mcp"
)

const liveEndpoint = "http://127.0.0.1:9466/mcp"

// Le 11 voci del server stdio (tool/brainiac_mcp_server.dart).
var liveWantTools = []string{
	"agent_runs", "backend_status", "code_dependents", "code_map",
	"enqueue_agent", "list_chats", "list_projects", "project_context",
	"read_chat", "read_memory", "remember",
}

// textOf concatena i blocchi di testo di un risultato di strumento.
func textOf(t *testing.T, what string, res *mcp.CallToolResult) string {
	t.Helper()
	if res.IsError {
		t.Fatalf("%s: lo strumento risponde con un errore", what)
	}
	var sb strings.Builder
	for _, c := range res.Content {
		if tc, ok := c.(*mcp.TextContent); ok {
			sb.WriteString(tc.Text)
		}
	}
	return sb.String()
}

// TestLiveRealClient prova il fronte MCP del gateway in esecuzione con il
// client vero dell'SDK. Salta senza GATEWAY_LIVE=1 (mai nel gate).
//
//	GATEWAY_LIVE=1 GATEWAY_LIVE_TOKEN=... [GATEWAY_LIVE_STDIO=build/brainiac-mcp] \
//	  go test -run Live -v ./internal/mcpfront/
func TestLiveRealClient(t *testing.T) {
	if os.Getenv("GATEWAY_LIVE") != "1" {
		t.Skip("prova dal vivo: imposta GATEWAY_LIVE=1 (e GATEWAY_LIVE_TOKEN)")
	}
	token := os.Getenv("GATEWAY_LIVE_TOKEN")
	if token == "" {
		t.Fatal("GATEWAY_LIVE_TOKEN non impostato: serve il token del client creato nella card del gateway")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 60*time.Second)
	defer cancel()

	c := mcp.NewClient(&mcp.Implementation{Name: "gateway-live", Version: "0"}, nil)
	sess, err := c.Connect(ctx, &mcp.StreamableClientTransport{
		Endpoint:             liveEndpoint,
		HTTPClient:           &http.Client{Transport: bearer{token}},
		DisableStandaloneSSE: true,
		MaxRetries:           -1,
	}, nil)
	if err != nil {
		t.Fatalf("connessione a %s fallita (app aperta? token valido?): %v", liveEndpoint, err)
	}
	defer sess.Close()

	lt, err := sess.ListTools(ctx, nil)
	if err != nil {
		t.Fatalf("tools/list: %v", err)
	}
	var got []string
	for _, tl := range lt.Tools {
		got = append(got, tl.Name)
	}
	sort.Strings(got)
	if strings.Join(got, ",") != strings.Join(liveWantTools, ",") {
		t.Fatalf("strumenti = %v, attesi %v", got, liveWantTools)
	}

	lp, err := sess.CallTool(ctx, &mcp.CallToolParams{Name: "list_projects", Arguments: map[string]any{}})
	if err != nil {
		t.Fatalf("list_projects: %v", err)
	}
	gwProjects := textOf(t, "list_projects", lp)

	bs, err := sess.CallTool(ctx, &mcp.CallToolParams{Name: "backend_status", Arguments: map[string]any{}})
	if err != nil {
		t.Fatalf("backend_status: %v", err)
	}
	t.Logf("backend_status: %s", textOf(t, "backend_status", bs))

	exe := os.Getenv("GATEWAY_LIVE_STDIO")
	if exe == "" {
		t.Log("GATEWAY_LIVE_STDIO non impostato: confronto con lo stdio saltato")
		return
	}
	sc := mcp.NewClient(&mcp.Implementation{Name: "gateway-live-stdio", Version: "0"}, nil)
	ssess, err := sc.Connect(ctx, &mcp.CommandTransport{Command: exec.Command(exe)}, nil)
	if err != nil {
		t.Fatalf("avvio dello stdio %s fallito: %v", exe, err)
	}
	defer ssess.Close()
	sp, err := ssess.CallTool(ctx, &mcp.CallToolParams{Name: "list_projects", Arguments: map[string]any{}})
	if err != nil {
		t.Fatalf("list_projects (stdio): %v", err)
	}
	if stdio := textOf(t, "list_projects (stdio)", sp); stdio != gwProjects {
		t.Fatalf("list_projects differisce fra gateway (%d byte) e stdio (%d byte)", len(gwProjects), len(stdio))
	}
	t.Logf("list_projects identico byte per byte (%d byte)", len(gwProjects))
}
