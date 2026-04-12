import { Moon, Sun } from 'lucide-react'
import { useTheme } from 'next-themes'

import { Chat } from '@/components/Chat'
import { IngestPage } from '@/components/ingest/IngestPage'
import { Button } from '@/components/ui/button'
import { Tabs, TabsContent, TabsList, TabsTrigger } from '@/components/ui/tabs'

function App() {
  const { theme, setTheme } = useTheme()

  return (
    <div className="flex h-screen flex-col bg-background">
      <header className="flex items-center justify-between border-b px-4 py-3">
        <div>
          <h1 className="text-lg font-semibold">Zekra — Memory Care</h1>
          <p className="text-sm text-muted-foreground">
            Helping you remember the people you love
          </p>
        </div>
        <Button
          variant="ghost"
          size="icon"
          onClick={() => setTheme(theme === 'dark' ? 'light' : 'dark')}
        >
          <Sun className="h-4 w-4 dark:hidden" />
          <Moon className="hidden h-4 w-4 dark:block" />
        </Button>
      </header>
      <Tabs defaultValue="chat" className="flex min-h-0 flex-1 flex-col">
        <TabsList className="mx-4 mt-2 w-fit">
          <TabsTrigger value="chat">Chat</TabsTrigger>
          <TabsTrigger value="ingest">Manage Photos</TabsTrigger>
        </TabsList>
        <TabsContent value="chat" className="flex min-h-0 flex-1 flex-col">
          <Chat />
        </TabsContent>
        <TabsContent value="ingest" className="flex min-h-0 flex-1 flex-col">
          <IngestPage />
        </TabsContent>
      </Tabs>
    </div>
  )
}

export default App
